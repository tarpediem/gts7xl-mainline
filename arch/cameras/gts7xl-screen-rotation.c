/* SPDX-License-Identifier: MIT */
/*
 * Writes the rotation of the screen (wl_output transform, 0 to 3) to
 * $XDG_RUNTIME_DIR/gts7xl-screen-rotation whenever it changes. The PipeWire camera
 * plugin reads it to keep the pictures upright. Follows the built-in panel only.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wayland-client.h>

struct output {
	int transform, internal;
};

static void save(int transform)
{
	const char *dir = getenv("XDG_RUNTIME_DIR");
	char path[256], tmp[264];
	FILE *f;

	snprintf(path, sizeof(path), "%s/gts7xl-screen-rotation", dir ? dir : "/tmp");
	snprintf(tmp, sizeof(tmp), "%s.new", path);
	f = fopen(tmp, "w");
	if (!f)
		return;
	fprintf(f, "%d\n", transform & 3);
	fclose(f);
	rename(tmp, path);
}

static void geometry(void *data, struct wl_output *o, int32_t x, int32_t y, int32_t w,
		     int32_t h, int32_t sub, const char *make, const char *model, int32_t t)
{
	((struct output *)data)->transform = t;
}
static void mode(void *data, struct wl_output *o, uint32_t f, int32_t w, int32_t h, int32_t r) {}
static void scale(void *data, struct wl_output *o, int32_t s) {}
static void description(void *data, struct wl_output *o, const char *d) {}
static void name(void *data, struct wl_output *o, const char *n)
{
	((struct output *)data)->internal = !strncmp(n, "DSI", 3);
}
static void done(void *data, struct wl_output *o)
{
	struct output *out = data;

	if (out->internal)
		save(out->transform);
}
static const struct wl_output_listener output_listener = {
	geometry, mode, done, scale, name, description
};

static void global(void *data, struct wl_registry *r, uint32_t id, const char *iface, uint32_t v)
{
	if (strcmp(iface, "wl_output") || v < 4)
		return;
	wl_output_add_listener(wl_registry_bind(r, id, &wl_output_interface, 4),
			       &output_listener, calloc(1, sizeof(struct output)));
}
static void global_remove(void *data, struct wl_registry *r, uint32_t id) {}
static const struct wl_registry_listener registry_listener = { global, global_remove };

int main(void)
{
	struct wl_display *d = wl_display_connect(NULL);

	if (!d)
		return 1;
	wl_registry_add_listener(wl_display_get_registry(d), &registry_listener, NULL);
	while (wl_display_dispatch(d) != -1)
		;
	return 1;
}
