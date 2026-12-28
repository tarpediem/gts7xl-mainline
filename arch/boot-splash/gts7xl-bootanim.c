// SPDX-License-Identifier: GPL-2.0-only
/*
 * Boot animation of the gts7xl: plays a video on the panel through KMS, from the start of the
 * system until the compositor comes.
 *
 *   gts7xl-bootanim play DIR      DIR/anim.mp4 (intro, then the loop from its second key frame on;
 *                                 H.264 without B-frames, 4:2:0, BT.601 limited range) and
 *                                 DIR/end.nv12 (last picture, raw NV12, same size)
 *   gts7xl-bootanim finish        ask the player to fade to the last picture and to let go of the
 *                                 display; returns when it is done (at once if nothing plays)
 *
 * The player never blocks the boot for long: finish waits at most FINISH_MS. Without a finish
 * the player stops after GIVE_UP_S and the text console shows again. So does it on any error.
 *
 * build: gcc -O3 -o gts7xl-bootanim gts7xl-bootanim.c \
 *            $(pkg-config --cflags --libs libdrm libavformat libavcodec libavutil) -lpthread
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

#include <drm_fourcc.h>
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <xf86drm.h>
#include <xf86drmMode.h>

#define SOCKET_NAME	"gts7xl-bootanim"	/* abstract socket: any user may ask */
#define FINISH_MS	4000
#define GIVE_UP_S	45
#define FADE_FRAMES	24
#define LINGER_S	12	/* keep the picture up while the compositor starts */
#define BUFFERS		3

struct buffer {
	uint32_t fb, handle, pitch;
	uint8_t *map;
	size_t size;
};

struct display {
	int fd;
	uint32_t crtc, connector;
	drmModeModeInfo mode;
	struct buffer buf[BUFFERS];
	int next;
	int flip_pending, started;
};

static int say(const char *what)
{
	fprintf(stderr, "gts7xl-bootanim: %s: %s\n", what, strerror(errno));
	return -1;
}

static int64_t now_us(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_MONOTONIC, &ts);
	return ts.tv_sec * 1000000LL + ts.tv_nsec / 1000;
}

static socklen_t socket_address(struct sockaddr_un *sa)
{
	memset(sa, 0, sizeof(*sa));
	sa->sun_family = AF_UNIX;
	strcpy(sa->sun_path + 1, SOCKET_NAME);
	return offsetof(struct sockaddr_un, sun_path) + 1 + strlen(SOCKET_NAME);
}

/* ---------------------------------------------------------------- display */

static int find_output(struct display *d)
{
	drmModeRes *res = drmModeGetResources(d->fd);
	int i, j, found = -1;

	if (!res)
		return -1;
	for (i = 0; i < res->count_connectors && found; i++) {
		drmModeConnector *c = drmModeGetConnectorCurrent(d->fd, res->connectors[i]);

		if (!c)
			continue;
		if (c->connector_type == DRM_MODE_CONNECTOR_DSI &&
		    c->connection == DRM_MODE_CONNECTED && c->count_modes) {
			d->connector = c->connector_id;
			d->mode = c->modes[0];
			for (j = 0; j < c->count_encoders && found; j++) {
				drmModeEncoder *e = drmModeGetEncoder(d->fd, c->encoders[j]);

				if (!e)
					continue;
				if (e->crtc_id)
					d->crtc = e->crtc_id;
				else if (e->possible_crtcs)
					d->crtc = res->crtcs[__builtin_ctz(e->possible_crtcs)];
				if (d->crtc)
					found = 0;
				drmModeFreeEncoder(e);
			}
		}
		drmModeFreeConnector(c);
	}
	drmModeFreeResources(res);
	return found;
}

static int open_display(struct display *d)
{
	char path[32];
	int i;

	for (i = 0; i < 8; i++) {
		snprintf(path, sizeof(path), "/dev/dri/card%d", i);
		d->fd = open(path, O_RDWR | O_CLOEXEC);
		if (d->fd < 0)
			continue;
		if (!find_output(d))
			return 0;
		close(d->fd);
	}
	errno = ENODEV;
	return say("no panel");
}

/* One NV12 frame: luma, then interleaved chroma, in one dumb buffer. */
static int make_buffer(struct display *d, struct buffer *b, int w, int h)
{
	uint32_t handles[4] = { 0 }, pitches[4] = { 0 }, offsets[4] = { 0 };
	uint64_t offset;

	if (drmModeCreateDumbBuffer(d->fd, w, h * 3 / 2, 8, 0, &b->handle, &b->pitch,
				    &(uint64_t){ 0 }))
		return say("dumb buffer");
	b->size = (size_t)b->pitch * h * 3 / 2;
	handles[0] = handles[1] = b->handle;
	pitches[0] = pitches[1] = b->pitch;
	offsets[1] = b->pitch * h;
	if (drmModeAddFB2(d->fd, w, h, DRM_FORMAT_NV12, handles, pitches, offsets, &b->fb, 0))
		return say("framebuffer");
	if (drmModeMapDumbBuffer(d->fd, b->handle, &offset))
		return say("map");
	b->map = mmap(NULL, b->size, PROT_READ | PROT_WRITE, MAP_SHARED, d->fd, offset);
	return b->map == MAP_FAILED ? say("mmap") : 0;
}

static void on_flip(int fd, unsigned int seq, unsigned int s, unsigned int us, void *data)
{
	(void)fd; (void)seq; (void)s; (void)us;
	((struct display *)data)->flip_pending = 0;
}

static void wait_flip(struct display *d)
{
	drmEventContext ev = { .version = 2, .page_flip_handler = on_flip };
	struct pollfd p = { .fd = d->fd, .events = POLLIN };

	while (d->flip_pending) {
		if (poll(&p, 1, 200) <= 0) {
			d->flip_pending = 0;	/* a lost event must not stop the boot */
			break;
		}
		drmHandleEvent(d->fd, &ev);
	}
}

static int show(struct display *d, struct buffer *b)
{
	if (!d->started) {
		if (drmModeSetCrtc(d->fd, d->crtc, b->fb, 0, 0, &d->connector, 1, &d->mode))
			return say("set crtc");
		d->started = 1;
		return 0;
	}
	wait_flip(d);
	if (drmModePageFlip(d->fd, d->crtc, b->fb, DRM_MODE_PAGE_FLIP_EVENT, d))
		return say("flip");
	d->flip_pending = 1;
	return 0;
}

/* ------------------------------------------------------------------ video */

struct video {
	AVFormatContext *file;
	AVCodecContext *dec;
	AVPacket **packets;
	int count, loop_start, next;
};

static int open_video(struct video *v, const char *path)
{
	const AVCodec *codec;
	AVPacket *p;

	if (avformat_open_input(&v->file, path, NULL, NULL) < 0)
		return say(path);
	codec = avcodec_find_decoder(v->file->streams[0]->codecpar->codec_id);
	v->dec = codec ? avcodec_alloc_context3(codec) : NULL;
	if (!v->dec || avcodec_parameters_to_context(v->dec, v->file->streams[0]->codecpar) < 0)
		return say("decoder");
	v->dec->thread_count = 4;
	if (avcodec_open2(v->dec, codec, NULL) < 0)
		return say("decoder");
	while ((p = av_packet_alloc()) && av_read_frame(v->file, p) >= 0) {
		p->pts = p->dts = AV_NOPTS_VALUE;
		v->packets = realloc(v->packets, (v->count + 1) * sizeof(*v->packets));
		if (v->count && (p->flags & AV_PKT_FLAG_KEY) && !v->loop_start)
			v->loop_start = v->count;
		v->packets[v->count++] = p;
	}
	return v->count > 1 && v->loop_start ? 0 : say("no loop in the video");
}

/* The next frame; the loop part starts over for ever. */
static int next_frame(struct video *v, AVFrame *f)
{
	int ret;

	while ((ret = avcodec_receive_frame(v->dec, f)) == AVERROR(EAGAIN)) {
		if (avcodec_send_packet(v->dec, v->packets[v->next]) < 0)
			return -1;
		if (++v->next == v->count)
			v->next = v->loop_start;
	}
	return ret;
}

/* Copy a 4:2:0 frame into the buffer; k = 0..256 mixes the last picture in. */
static void draw(const struct buffer *b, const AVFrame *f, const uint8_t *end, int k)
{
	int w = f->width, h = f->height, x, y;
	static uint8_t line[8192];

	for (y = 0; y < h * 3 / 2; y++) {
		uint8_t *restrict to = b->map + (size_t)y * b->pitch;
		const uint8_t *restrict e = end + (size_t)y * w;
		const uint8_t *restrict from;

		if (y < h) {
			from = f->data[0] + (ptrdiff_t)y * f->linesize[0];
		} else {
			const uint8_t *restrict u = f->data[1] + (ptrdiff_t)(y - h) * f->linesize[1];
			const uint8_t *restrict v = f->data[2] + (ptrdiff_t)(y - h) * f->linesize[2];

			for (x = 0; x < w / 2; x++) {
				line[2 * x] = u[x];
				line[2 * x + 1] = v[x];
			}
			from = line;
		}
		if (!k)
			memcpy(to, from, w);
		else
			for (x = 0; x < w; x++)
				to[x] = (from[x] * (256 - k) + e[x] * k + 128) >> 8;
	}
}

/* ----------------------------------------------------------------- player */

static int play(const char *dir)
{
	struct display d = { 0 };
	struct video v = { 0 };
	struct sockaddr_un sa;
	socklen_t salen = socket_address(&sa);
	int64_t period, due, begin = now_us();
	int listener, client = -1, i, w, h, frame_no = 0, late = 0, fade = -1, fd;
	uint8_t *end;
	char path[256];
	AVFrame *f = av_frame_alloc();
	struct stat st;

	/* before anything slow: finish must find us */
	listener = socket(AF_UNIX, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0);
	if (listener < 0 || bind(listener, (struct sockaddr *)&sa, salen) || listen(listener, 2))
		return say("socket");

	snprintf(path, sizeof(path), "%s/anim.mp4", dir);
	if (open_video(&v, path) || open_display(&d))
		return 1;
	w = v.dec->width;
	h = v.dec->height;
	if (w != d.mode.hdisplay || h != d.mode.vdisplay || w > 8192) {
		errno = EINVAL;
		return say("the video does not have the size of the panel");
	}
	snprintf(path, sizeof(path), "%s/end.nv12", dir);
	fd = open(path, O_RDONLY | O_CLOEXEC);
	if (fd < 0 || fstat(fd, &st) || st.st_size != (off_t)w * h * 3 / 2)
		return say(path);
	end = mmap(NULL, st.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
	if (end == MAP_FAILED)
		return say(path);
	readahead(fd, 0, st.st_size);
	for (i = 0; i < BUFFERS; i++)
		if (make_buffer(&d, &d.buf[i], w, h))
			return 1;
	if (drmSetMaster(d.fd))
		return say("the display is taken");

	period = 1000000LL * v.file->streams[0]->avg_frame_rate.den /
		 v.file->streams[0]->avg_frame_rate.num;
	due = now_us();
	fprintf(stderr, "gts7xl-bootanim: %dx%d, ready after %lld ms\n", w, h,
		(long long)(due - begin) / 1000);

	for (;; frame_no++) {
		int k = 0;

		if (next_frame(&v, f) < 0)
			return say("decode");
		if (client < 0)
			client = accept4(listener, NULL, NULL, SOCK_CLOEXEC);
		/* the intro is never cut: the bird must be there before it fades */
		if (client >= 0 && fade < 0 && frame_no >= v.loop_start - FADE_FRAMES / 3)
			fade = 0;
		if (fade >= 0) {
			float t = (float)++fade / FADE_FRAMES;

			k = (int)(256 * t * t * (3 - 2 * t) + .5f);
		}
		draw(&d.buf[d.next], f, end, k);
		av_frame_unref(f);

		due += period;
		if (now_us() > due) {
			late++;
			due = now_us();
		} else {
			struct timespec ts = { due / 1000000, due % 1000000 * 1000 };

			clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &ts, NULL);
		}
		if (show(&d, &d.buf[d.next]))
			return 1;
		d.next = (d.next + 1) % BUFFERS;
		if (fade == FADE_FRAMES)
			break;
		if (now_us() - begin > GIVE_UP_S * 1000000LL) {
			fprintf(stderr, "gts7xl-bootanim: nobody took over, stopping\n");
			return 1;
		}
	}
	wait_flip(&d);
	drmDropMaster(d.fd);
	fprintf(stderr, "gts7xl-bootanim: done, %d frames, %d late\n", frame_no + 1, late);
	if (write(client, "k", 1) < 0)
		say("answer");
	close(client);
	close(listener);
	/*
	 * The picture lives as long as our file descriptor, and the text console would come back
	 * if we were the last user of the display: wait for the compositor.
	 */
	sleep(LINGER_S);
	return 0;
}

static int finish(void)
{
	struct sockaddr_un sa;
	socklen_t salen = socket_address(&sa);
	struct pollfd p = { .events = POLLIN };
	int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);

	if (fd < 0 || connect(fd, (struct sockaddr *)&sa, salen))
		return 0;	/* nothing plays */
	p.fd = fd;
	poll(&p, 1, FINISH_MS);	/* an answer, or the player died: go on */
	return 0;
}

int main(int argc, char **argv)
{
	if (argc == 3 && !strcmp(argv[1], "play"))
		return play(argv[2]);
	if (argc == 2 && !strcmp(argv[1], "finish"))
		return finish();
	fprintf(stderr, "usage: %s play DIR | finish\n", argv[0]);
	return 2;
}
