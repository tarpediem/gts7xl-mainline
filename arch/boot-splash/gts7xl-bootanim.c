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
 *   gts7xl-bootanim stop DIR      shutdown: waits for the compositor to leave, fades from the last
 *                                 picture to the bird of DIR/off.mp4 (loop, then the way out from
 *                                 its second key frame on), which burns down on finish; the black
 *                                 picture stays until the power goes
 *   gts7xl-bootanim charge DIR    charging screen of a tablet that is "off": the bird of the loop fills
 *                                 with light up to the battery level (DIR/digits.bin: the figures).
 *                                 Power shows it again, holding Power starts the system.
 *                                 Exit status: 10 start the system, 11 charger gone, else an error
 *
 * The player never blocks the boot for long: finish waits at most FINISH_MS. Without a finish
 * the player stops after GIVE_UP_S and the text console shows again. So does it on any error.
 *
 * build: gcc -O3 -o gts7xl-bootanim gts7xl-bootanim.c \
 *            $(pkg-config --cflags --libs libdrm libavformat libavcodec libavutil) -lpthread -lm
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <linux/input.h>
#include <math.h>
#include <poll.h>
#include <pthread.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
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

/* ---------------------------------------------------------------- shutdown */

#define TAKE_MS		60000		/* the session may take its time to end */
#define STUCK_S		90		/* then let the text console show what is going on */

static int stop(const char *dir)
{
	struct display d = { 0 };
	struct video v = { 0 };
	struct sockaddr_un sa;
	socklen_t salen = socket_address(&sa);
	int64_t begin = now_us(), due;
	int listener, client = -1, leaving = 0, i, fd, w, h, frame_no = 0;
	AVFrame *f = av_frame_alloc();
	uint8_t *end;
	char path[256];

	listener = socket(AF_UNIX, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0);
	if (listener < 0 || bind(listener, (struct sockaddr *)&sa, salen) || listen(listener, 2))
		return say("socket");
	snprintf(path, sizeof(path), "%s/off.mp4", dir);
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
	end = fd < 0 ? MAP_FAILED : mmap(NULL, (size_t)w * h * 3 / 2, PROT_READ,
					 MAP_PRIVATE | MAP_POPULATE, fd, 0);
	if (end == MAP_FAILED)
		return say(path);
	for (i = 0; i < BUFFERS; i++)
		if (make_buffer(&d, &d.buf[i], w, h))
			return 1;
	while (drmSetMaster(d.fd)) {
		struct pollfd p = { .fd = listener, .events = POLLIN };

		/* everything has stopped and the display is still not ours: do not hold it up */
		if (poll(&p, 1, 0) > 0 || now_us() - begin > TAKE_MS * 1000LL)
			return say("the display was never free");
		usleep(20000);
	}
	due = now_us();
	fprintf(stderr, "gts7xl-bootanim: display free after %lld ms\n", (long long)(due - begin) / 1000);

	for (;; frame_no++) {
		float t = frame_no < FADE_FRAMES ? 1 - (float)frame_no / FADE_FRAMES : 0;

		if (client < 0)
			client = accept4(listener, NULL, NULL, SOCK_CLOEXEC);
		if (client >= 0 && !leaving && frame_no >= FADE_FRAMES) {
			leaving = 1;
			avcodec_flush_buffers(v.dec);
			v.next = v.loop_start;
		}
		/* the decoder keeps a few frames back: count what comes out */
		while ((i = avcodec_receive_frame(v.dec, f)) == AVERROR(EAGAIN)) {
			if (leaving && v.next == v.count) {
				avcodec_send_packet(v.dec, NULL);
				continue;
			}
			if (avcodec_send_packet(v.dec, v.packets[v.next]) < 0)
				return say("decode");
			if (++v.next == v.loop_start && !leaving)
				v.next = 0;
		}
		if (i == AVERROR_EOF)
			break;
		if (i < 0)
			return say("decode");
		draw(&d.buf[d.next], f, end, (int)(256 * t * t * (3 - 2 * t) + .5f));
		av_frame_unref(f);
		due += 33333;
		if (now_us() > due)
			due = now_us();
		else
			clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME,
					&(struct timespec){ due / 1000000, due % 1000000 * 1000 }, NULL);
		if (show(&d, &d.buf[d.next]))
			return 1;
		d.next = (d.next + 1) % BUFFERS;
		if (!leaving && now_us() - begin > STUCK_S * 1000000LL)
			return 1;
	}
	wait_flip(&d);
	if (write(client, "k", 1) < 0)
		say("answer");
	sleep(30);
	return 0;
}

/* ---------------------------------------------------------------- charging */

#define BATTERY		"/sys/class/power_supply/max170xx_battery/capacity"
#define CHARGER		"/sys/class/power_supply/max77705-charger/online"
#define SHOW_US		12000000LL	/* then the screen goes off (OLED) */
#define HOLD_US		900000LL	/* Power held: start the system */
#define PROBE_US	20000000LL	/* the charger driver may still be coming up */
#define GONE_US		3000000LL
#define FADE		12		/* frames */
#define BIRD_TOP	0.09f		/* the bird in the picture, share of the height */
#define BIRD_BOTTOM	0.71f
#define GLYPH_W		200
#define GLYPH_H		260

struct digits {
	uint16_t advance[11];		/* 0-9, % */
	uint8_t shape[11][GLYPH_H][GLYPH_W];
};

static int read_number(const char *path)
{
	FILE *f = fopen(path, "re");
	int n = -1;

	if (f) {
		if (fscanf(f, "%d", &n) != 1)
			n = -1;
		fclose(f);
	}
	return n;
}

static int open_power_key(void)
{
	char path[32], name[64];
	int i, fd;

	for (i = 0; i < 32; i++) {
		snprintf(path, sizeof(path), "/dev/input/event%d", i);
		fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
		if (fd < 0)
			continue;
		if (ioctl(fd, EVIOCGNAME(sizeof(name)), name) > 0 && !strcmp(name, "pm8941_pwrkey"))
			return fd;
		close(fd);
	}
	errno = ENODEV;
	return say("no power key");
}

/* level 0..1: lit below the line, a shadow of itself above; light 0..1: fade of everything */
static void draw_charge(const struct buffer *b, const AVFrame *f, const struct digits *dg,
			float level, int percent, float light, float t)
{
	static uint16_t gain[8192];
	static uint8_t row[8192];
	static float wave[8192];
	int w = f->width, h = f->height, x, y, i, n, left, top = h * 82 / 100;
	float line = h * (BIRD_BOTTOM - level * (BIRD_BOTTOM - BIRD_TOP));
	int glyph[4], at[4];
	char text[8];

	for (x = 0; x < w; x++)
		wave[x] = line + 9 * sinf(x * .011f + 2.1f * t) + 6 * sinf(x * .027f - 3.3f * t);

	n = snprintf(text, sizeof(text), "%d", percent);
	for (i = 0, left = 0; i <= n && i < 4; i++) {
		glyph[i] = i < n ? text[i] - '0' : 10;
		at[i] = left;
		left += dg->advance[glyph[i]];
	}
	n = i;
	for (i = 0; i < n; i++)
		at[i] += (w - left) / 2;

	for (y = 0; y < h * 3 / 2; y++) {
		uint8_t *restrict to = b->map + (size_t)y * b->pitch;
		int chroma = y >= h, py = chroma ? 2 * (y - h) : y, zero = chroma ? 128 : 16;
		float low = chroma ? .45f : .13f;

		if (!chroma) {
			memcpy(row, f->data[0] + (ptrdiff_t)y * f->linesize[0], w);
		} else {
			const uint8_t *restrict u = f->data[1] + (ptrdiff_t)(y - h) * f->linesize[1];
			const uint8_t *restrict v = f->data[2] + (ptrdiff_t)(y - h) * f->linesize[2];

			for (x = 0; x < w / 2; x++) {
				row[2 * x] = u[x];
				row[2 * x + 1] = v[x];
			}
		}
		if (fabsf(py - line) > 140) {
			uint16_t g = 256 * light * (py > line ? 1 : low);

			for (x = 0; x < w; x++)
				gain[x] = g;
		} else {
			for (x = 0; x < w; x++) {
				float d = py - wave[chroma ? x & ~1 : x], k = d / 50 + .5f, g;

				k = k < 0 ? 0 : k > 1 ? 1 : k;
				g = low + (1 - low) * k * k * (3 - 2 * k);
				if (!chroma)
					g += 1.1f / (1 + d * d / 500);	/* the line glows */
				gain[x] = 256 * light * g;
			}
		}
		for (x = 0; x < w; x++) {
			int p = zero + (((row[x] - zero) * gain[x]) >> 8);

			to[x] = p > 235 ? 235 : p < 16 ? 16 : p;
		}
		if (py < top || py >= top + GLYPH_H)
			continue;
		for (i = 0; i < n; i++) {
			const uint8_t *s = dg->shape[glyph[i]][py - top];

			for (x = 0; x < GLYPH_W; x++) {
				int a = s[x] * light, px = at[i] + x;

				if (!a || px < 0 || px >= w)
					continue;
				if (!chroma)
					to[px] = 16 + ((row[px] - 16) * (255 - a) + 205 * a) / 255;
				else
					to[px] = 128 + (px & 1 ? 9 : 7) * a / 255;
			}
		}
	}
}

static int charge(const char *dir)
{
	struct display d = { 0 };
	struct video v = { 0 };
	static struct digits dg;
	struct pollfd key = { .events = POLLIN };
	int64_t start = now_us(), until = start + SHOW_US, pressed = 0, gone = 0, due = 0, checked = 0;
	int i, percent = 0, on = 0, frame = 0, seen = 0, result = 0, first = 1;
	float level = 0, light = 0;
	char path[256];
	AVFrame *f = av_frame_alloc();
	FILE *file;

	snprintf(path, sizeof(path), "%s/digits.bin", dir);
	file = fopen(path, "re");
	if (!file || fread(&dg, sizeof(dg), 1, file) != 1)
		return say(path);
	fclose(file);
	snprintf(path, sizeof(path), "%s/anim.mp4", dir);
	key.fd = open_power_key();
	if (key.fd < 0 || open_video(&v, path) || open_display(&d))
		return 1;
	if (v.dec->width != d.mode.hdisplay || v.dec->height != d.mode.vdisplay || v.dec->width > 8192) {
		errno = EINVAL;
		return say("the video does not have the size of the panel");
	}
	v.next = v.loop_start;
	for (i = 0; i < BUFFERS; i++)
		if (make_buffer(&d, &d.buf[i], v.dec->width, v.dec->height))
			return 1;
	if (drmSetMaster(d.fd))
		return say("the display is taken");

	while (!result || light > 0) {
		struct input_event ev;
		int64_t now;

		poll(&key, 1, on || first ? 0 : 1000);
		now = now_us();
		while (read(key.fd, &ev, sizeof(ev)) == sizeof(ev)) {
			if (ev.type != EV_KEY || ev.code != KEY_POWER || ev.value > 1)
				continue;
			pressed = ev.value ? now : 0;
			until = now + SHOW_US;
		}
		if (pressed && now - pressed > HOLD_US && !result)
			result = 10;
		if (now - checked > 1000000) {
			int online = read_number(CHARGER), p = read_number(BATTERY);

			checked = now;
			if (p >= 0)
				percent = p > 100 ? 100 : p;
			seen |= online == 1;
			if (online == 1 || (!seen && now - start < PROBE_US))
				gone = 0;
			else if (!gone)
				gone = now;
			else if (now - gone > GONE_US && !result)
				result = 11;
		}
		first = 0;

		if (!on && (result || now > until)) {
			if (result)
				break;
			continue;
		}
		if (!on) {
			on = 1;
			level = 0;
			due = now;
		}
		/* fade in, then out at the end of the time or before leaving */
		light += (result || now > until ? -1.f : 1.f) / FADE;
		light = light > 1 ? 1 : light < 0 ? 0 : light;
		level += (percent / 100.f - level) * .06f;

		if (next_frame(&v, f) < 0)
			return say("decode");
		draw_charge(&d.buf[d.next], f, &dg, level, percent, light * light, frame++ / 30.f);
		av_frame_unref(f);
		due += 33333;
		if (now_us() > due)
			due = now_us();
		else
			clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME,
					&(struct timespec){ due / 1000000, due % 1000000 * 1000 }, NULL);
		if (show(&d, &d.buf[d.next]))
			return 1;
		d.next = (d.next + 1) % BUFFERS;

		if (light == 0 && !result) {
			wait_flip(&d);
			if (drmModeSetCrtc(d.fd, d.crtc, 0, 0, 0, NULL, 0, NULL))
				say("screen off");
			d.started = 0;
			on = 0;
		}
	}
	wait_flip(&d);
	fprintf(stderr, "gts7xl-bootanim: charging screen left, %d %%, status %d\n", percent, result);
	return result;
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
	if (argc == 3 && !strcmp(argv[1], "stop"))
		return stop(argv[2]);
	if (argc == 3 && !strcmp(argv[1], "charge"))
		return charge(argv[2]);
	if (argc == 2 && !strcmp(argv[1], "finish"))
		return finish();
	fprintf(stderr, "usage: %s play DIR | stop DIR | charge DIR | finish\n", argv[0]);
	return 2;
}
