// scanout-check's window: fullscreen, drawn in a format with alpha and
// marked opaque all over, as Chrome and mpv draw theirs.
//
//   scanout-check-window viewport|scale|dmabuf
//
// viewport: one buffer pixel for each pixel of the display, its size the
// window's times the display's scale, shown at the window's size through
// wp_viewporter, as a client of a fractional scale draws; shared memory,
// ARGB8888.
// scale: a buffer at twice the window's size, with wl_surface's buffer
// scale 2, as a client that knows only whole scales draws; shared memory,
// ARGB8888.
// dmabuf: as viewport, in a buffer of the graphics card (GBM, linear,
// through linux-dmabuf) in ABGR8888, Chrome's format, which a display can
// show as it is: direct scanout may take it.
//
// It draws once per configure and runs until it is closed or killed.

#define _GNU_SOURCE
#include <drm_fourcc.h>
#include <fcntl.h>
#include <gbm.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
#include <wayland-client.h>

#include "fractional-scale-v1-client-protocol.h"
#include "linux-dmabuf-v1-client-protocol.h"
#include "viewporter-client-protocol.h"
#include "xdg-shell-client-protocol.h"

static struct wl_compositor *compositor;
static struct wl_shm *shm;
static struct xdg_wm_base *wm_base;
static struct wp_viewporter *viewporter;
static struct wp_fractional_scale_manager_v1 *fractional_manager;
static struct zwp_linux_dmabuf_v1 *dmabuf;
static struct gbm_device *gbm;
static struct wl_surface *surface;
static struct wp_viewport *viewport;
static int use_viewport, use_dmabuf, width = 800, height = 450, running = 1, configured, scale_known;
static uint32_t scale120 = 120;

static void registry_global(void *data, struct wl_registry *registry, uint32_t name, const char *interface,
                            uint32_t version) {
    (void)data;
    if (strcmp(interface, wl_compositor_interface.name) == 0)
        compositor = wl_registry_bind(registry, name, &wl_compositor_interface, 4);
    else if (strcmp(interface, wl_shm_interface.name) == 0)
        shm = wl_registry_bind(registry, name, &wl_shm_interface, 1);
    else if (strcmp(interface, xdg_wm_base_interface.name) == 0)
        wm_base = wl_registry_bind(registry, name, &xdg_wm_base_interface, 1);
    else if (strcmp(interface, wp_viewporter_interface.name) == 0)
        viewporter = wl_registry_bind(registry, name, &wp_viewporter_interface, 1);
    else if (strcmp(interface, wp_fractional_scale_manager_v1_interface.name) == 0)
        fractional_manager = wl_registry_bind(registry, name, &wp_fractional_scale_manager_v1_interface, 1);
    else if (strcmp(interface, zwp_linux_dmabuf_v1_interface.name) == 0 && version >= 3)
        dmabuf = wl_registry_bind(registry, name, &zwp_linux_dmabuf_v1_interface, 3);
}

static void registry_global_remove(void *data, struct wl_registry *registry, uint32_t name) {
    (void)data, (void)registry, (void)name;
}

static const struct wl_registry_listener registry_listener = {registry_global, registry_global_remove};

static void wm_ping(void *data, struct xdg_wm_base *base, uint32_t serial) {
    (void)data;
    xdg_wm_base_pong(base, serial);
}

static const struct xdg_wm_base_listener wm_listener = {wm_ping};

static void draw(void);

// The display's scale comes once the window is on the display, so after its
// first buffer, drawn at scale 1, which Hyprland takes for opaque with or
// without the fix: the buffer is drawn again at the display's scale, and
// tools/scanout-check waits for that one.
static void preferred_scale(void *data, struct wp_fractional_scale_v1 *fractional, uint32_t scale) {
    (void)data, (void)fractional;
    int changed = scale != scale120 || !scale_known;
    scale120 = scale;
    scale_known = 1;
    if (changed && configured)
        draw();
}

static void buffer_release(void *data, struct wl_buffer *buffer) {
    (void)data;
    wl_buffer_destroy(buffer);
}

static const struct wl_buffer_listener buffer_listener = {buffer_release};

static void dmabuf_release(void *data, struct wl_buffer *buffer) {
    gbm_bo_destroy(data);
    wl_buffer_destroy(buffer);
}

static const struct wl_buffer_listener dmabuf_listener = {dmabuf_release};

// The buffer in the graphics card's memory, linear so that it can be filled
// through a mapping, in the colour draw() fills with (ABGR8888 holds it
// red-first).
static struct wl_buffer *dmabuf_buffer(int bw, int bh) {
    const uint64_t linear = DRM_FORMAT_MOD_LINEAR;
    struct gbm_bo *bo = gbm_bo_create_with_modifiers2(gbm, bw, bh, GBM_FORMAT_ABGR8888, &linear, 1, GBM_BO_USE_RENDERING);
    if (!bo) {
        perror("scanout-check-window: gbm_bo_create");
        exit(1);
    }
    uint32_t stride = 0;
    void *map = NULL;
    uint8_t *pixels = gbm_bo_map(bo, 0, 0, bw, bh, GBM_BO_TRANSFER_WRITE, &stride, &map);
    if (!pixels) {
        perror("scanout-check-window: gbm_bo_map");
        exit(1);
    }
    for (int y = 0; y < bh; y++)
        for (int x = 0; x < bw; x++)
            ((uint32_t *)(pixels + (size_t)y * stride))[x] = 0xff6e4622;
    gbm_bo_unmap(bo, map);

    int fd = gbm_bo_get_fd(bo);
    if (fd < 0) {
        perror("scanout-check-window: gbm_bo_get_fd");
        exit(1);
    }
    struct zwp_linux_buffer_params_v1 *params = zwp_linux_dmabuf_v1_create_params(dmabuf);
    zwp_linux_buffer_params_v1_add(params, fd, 0, gbm_bo_get_offset(bo, 0), gbm_bo_get_stride(bo), linear >> 32,
                                   linear & 0xffffffff);
    struct wl_buffer *buffer = zwp_linux_buffer_params_v1_create_immed(params, bw, bh, DRM_FORMAT_ABGR8888, 0);
    zwp_linux_buffer_params_v1_destroy(params);
    close(fd);
    wl_buffer_add_listener(buffer, &dmabuf_listener, bo);
    return buffer;
}

static const struct wp_fractional_scale_v1_listener fractional_listener = {preferred_scale};

// One opaque colour in every pixel, alpha included: the format has alpha,
// the content does not.
static void draw(void) {
    int bw = use_viewport ? (width * (int)scale120 + 60) / 120 : width * 2;
    int bh = use_viewport ? (height * (int)scale120 + 60) / 120 : height * 2;
    struct wl_buffer *buffer;
    if (use_dmabuf)
        buffer = dmabuf_buffer(bw, bh);
    else {
        int stride = bw * 4, size = stride * bh;
        int fd = memfd_create("scanout-check", MFD_CLOEXEC);
        if (fd < 0 || ftruncate(fd, size) < 0) {
            perror("scanout-check-window: memfd");
            exit(1);
        }
        uint32_t *pixels = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
        if (pixels == MAP_FAILED) {
            perror("scanout-check-window: mmap");
            exit(1);
        }
        for (int i = 0; i < bw * bh; i++)
            pixels[i] = 0xff22466e;
        munmap(pixels, size);

        struct wl_shm_pool *pool = wl_shm_create_pool(shm, fd, size);
        buffer = wl_shm_pool_create_buffer(pool, 0, bw, bh, stride, WL_SHM_FORMAT_ARGB8888);
        wl_shm_pool_destroy(pool);
        close(fd);
        wl_buffer_add_listener(buffer, &buffer_listener, NULL);
    }

    struct wl_region *opaque = wl_compositor_create_region(compositor);
    wl_region_add(opaque, 0, 0, width, height);
    wl_surface_set_opaque_region(surface, opaque);
    wl_region_destroy(opaque);

    if (use_viewport)
        wp_viewport_set_destination(viewport, width, height);
    else
        wl_surface_set_buffer_scale(surface, 2);
    wl_surface_attach(surface, buffer, 0, 0);
    wl_surface_damage_buffer(surface, 0, 0, bw, bh);
    wl_surface_commit(surface);
    printf("buffer %dx%d for a window of %dx%d\n", bw, bh, width, height);
    fflush(stdout);
}

static void surface_configure(void *data, struct xdg_surface *xdg_surface, uint32_t serial) {
    (void)data;
    xdg_surface_ack_configure(xdg_surface, serial);
    configured = 1;
    draw();
}

static const struct xdg_surface_listener surface_listener = {surface_configure};

static void toplevel_configure(void *data, struct xdg_toplevel *toplevel, int32_t w, int32_t h,
                               struct wl_array *states) {
    (void)data, (void)toplevel, (void)states;
    if (w > 0 && h > 0)
        width = w, height = h;
}

static void toplevel_close(void *data, struct xdg_toplevel *toplevel) {
    (void)data, (void)toplevel;
    running = 0;
}

static const struct xdg_toplevel_listener toplevel_listener = {.configure = toplevel_configure, .close = toplevel_close};

int main(int argc, char **argv) {
    if (argc != 2 || (strcmp(argv[1], "viewport") != 0 && strcmp(argv[1], "scale") != 0 && strcmp(argv[1], "dmabuf") != 0)) {
        fprintf(stderr, "usage: scanout-check-window viewport|scale|dmabuf\n");
        return 2;
    }
    use_dmabuf = strcmp(argv[1], "dmabuf") == 0;
    use_viewport = use_dmabuf || strcmp(argv[1], "viewport") == 0;
    if (use_dmabuf) {
        // The first render node, the graphics card the compositor draws with
        // on a computer with one.
        int node = open("/dev/dri/renderD128", O_RDWR | O_CLOEXEC);
        gbm = node < 0 ? NULL : gbm_create_device(node);
        if (!gbm) {
            perror("scanout-check-window: /dev/dri/renderD128");
            return 1;
        }
    }

    struct wl_display *display = wl_display_connect(NULL);
    if (!display) {
        fprintf(stderr, "scanout-check-window: no Wayland display\n");
        return 1;
    }
    struct wl_registry *registry = wl_display_get_registry(display);
    wl_registry_add_listener(registry, &registry_listener, NULL);
    wl_display_roundtrip(display);
    if (!compositor || !shm || !wm_base || (use_viewport && (!viewporter || !fractional_manager)) || (use_dmabuf && !dmabuf)) {
        fprintf(stderr, "scanout-check-window: the compositor lacks a protocol it needs\n");
        return 1;
    }
    xdg_wm_base_add_listener(wm_base, &wm_listener, NULL);

    surface = wl_compositor_create_surface(compositor);
    if (use_viewport) {
        viewport = wp_viewporter_get_viewport(viewporter, surface);
        struct wp_fractional_scale_v1 *fractional =
            wp_fractional_scale_manager_v1_get_fractional_scale(fractional_manager, surface);
        wp_fractional_scale_v1_add_listener(fractional, &fractional_listener, NULL);
    }
    struct xdg_surface *xdg_surface = xdg_wm_base_get_xdg_surface(wm_base, surface);
    xdg_surface_add_listener(xdg_surface, &surface_listener, NULL);
    struct xdg_toplevel *toplevel = xdg_surface_get_toplevel(xdg_surface);
    xdg_toplevel_add_listener(toplevel, &toplevel_listener, NULL);
    xdg_toplevel_set_app_id(toplevel, "scanout-check");
    xdg_toplevel_set_title(toplevel, "scanout-check");
    xdg_toplevel_set_fullscreen(toplevel, NULL);
    wl_surface_commit(surface);

    while (running && wl_display_dispatch(display) != -1) {
    }
    return 0;
}
