# Nova's Hyprland patches, offered to Hyprland

Each patch here as a pull request to hyprwm/Hyprland, for Andre to read, change and post himself: `xwayland-scale.patch` first, then `release-bind.patch` ([below](#release-binds-whose-modifier-is-let-go-first)), `xwayland-emulated-modes.patch` ([below](#x11-games-fullscreen-at-the-resolution-they-set)) `xwayland-relative-motion.patch` ([below](#a-pointer-motion-no-mouse-made-comes-with-a-zero-relative-motion)) `groupbar-gradient-column.patch` ([below](#group-bar-gradients-from-textures-one-pixel-wide)) and `stencil-without-depth.patch` ([below](#a-stencil-texture-without-a-depth-buffer)), `opaque-region-surface-size.patch` ([below](#a-window-is-opaque-when-its-opaque-region-covers-the-surface)), `scanout-format.patch` ([below](#direct-scanout-keeps-the-format-hyprland-draws-in)), `draw-straight.patch` ([below](#a-frame-without-effects-drawn-straight-into-the-displays-buffer)), `fadeout-blur-like-window.patch` ([below](#a-closing-windows-blur-as-strong-as-its-fade)) and `fadeout-fullscreen-place.patch` ([below](#a-window-closing-from-fullscreen-fades-from-its-own-place)), then `blur-stencil-when-needed.patch` ([below](#a-windows-blur-through-the-stencil-only-where-it-leaves-a-pixel-out)), `precomputed-blur-opaque.patch` ([below](#a-window-over-the-precomputed-blur-counted-as-opaque)) and `draw-straight-precomputed-blur.patch` ([below](#a-frame-with-a-precomputed-blur-drawn-straight)), in that order, and `aquamarine-event-lines.patch` ([below](#aquamarines-lines-for-each-input-event-off-with-hyprlands-logs)), `workspace-return-by-description.patch` ([below](#workspaces-go-back-to-their-display-not-to-its-connector)) `direct-scanout-own-card.patch` ([below](#no-direct-scanout-to-a-second-cards-display)) and `short-time-slice.patch` ([below](#a-short-time-slice-for-the-main-thread)), each on its own. Nothing here has been posted. `close-snapshot-before-unmap.patch` is not offered: it is Hyprland's own change, the snapshot part of cdf50901 on main ("output: hold closing tiles until replacement geometry is ready", 2026-11-10), carried until a release has it.

## Before posting

- **Hypr's AI policy:** the patch and this text were written with an AI agent. Read <https://github.com/hyprwm/.github/blob/main/policies/AI_USAGE.md> and the contributing guidelines (<https://wiki.hypr.land/contributing-and-debugging/issue-guidelines/>) first: they ask that a person makes and answers the pull request, and say what has to be disclosed. Rewrite the description below in your own words where the policy asks for it.
- **The wiki:** a new option is documented in hyprwm/hyprland-wiki, with a pull request of its own linked from this one. Its text is at the end.
- **Against main:** the patch is made on the tag v0.57.2. Rebase it on main and run the tests again before opening it (`cmake -DWITH_TESTS=ON`, `hyprland_gtests`). On main of 2026-11-25 (c58dd14e) all nine applied in order after two changes to `xwayland-scale.patch`: main reads boolean options as `Config::BOOL` (7d2c7921), so the lines it removes say `BOOL` there, and main already matches a point against the logical size in `waylandToXWaylandCoords()` (1d173d17), so that hunk only drops the option it no longer reads.
- **One commit or two:** the monitor lookup fix (below) stands on its own and can go first.

## Title

xwayland: add xwayland:scale, one scale for X11 windows on every monitor

## Description

Fixes the mixed-scale part of #6281.

One X server serves every monitor, and an X11 app draws at one scale. Today there are two choices, and both are wrong on monitors of different scales:

- `force_zero_scaling = false`: X11 windows are 1x, enlarged and blurry on a 2x monitor.
- `force_zero_scaling = true`: X11 coordinates are each monitor's own pixels. An app set to draw at 2x (Xft.dpi, XSETTINGS) is right on the 2x panel and twice its size on a 1x monitor beside it, and 1.33x its size on a 1.5x one.

This adds `xwayland:scale` (float, default 0). When set, X11 coordinates are the logical ones times that scale on every monitor, as GNOME and KDE do it:

- each monitor is told to XWayland (xdg-output logical size, and the row XWayland's outputs are laid out in) at its logical size times the scale; when the scale is the monitor's own, its pixel size, exactly as `force_zero_scaling` does now;
- an X11 window has the same logical size on every monitor, so it does not change size when moved between them;
- it is drawn 1:1 on a monitor of that scale, and scaled to its logical size on the others: shrunk on a lower-scale monitor, enlarged on a higher one. `use_nearest_neighbor` applies only where the window is enlarged, since nearest-neighbour shrinking drops pixels;
- input, popups, menus and override-redirect windows go through the same mapping.

A setup sets the app scale (Xft.dpi, `Gdk/WindowScalingFactor`) to the largest monitor scale, rounded up, and `xwayland:scale` to the same number: X11 apps are then sharp on the main HiDPI panel and the right size everywhere.

With `xwayland:scale = 0` nothing changes: the scale is the monitor's own with `force_zero_scaling`, else 1, as before.

Changing `xwayland:scale` or `force_zero_scaling` at runtime (`hyprctl eval`, a reload) rearranges XWayland's outputs and reconfigures mapped X11 windows, which keep their logical size.

### Also fixed

`waylandToXWaylandCoords` without a monitor finds the monitor nearest a Wayland coordinate. With `force_zero_scaling` it compared that logical coordinate with each monitor's pixel size (`m_transformedSize`), so on a scaled monitor the area it matched was too large. It now uses the logical size.

### How

- `CHyprXWaylandManager::xwaylandScale(monitor)`: the scale of X11 coordinates on a monitor; `xwaylandSize(monitor)`: its size in them. Every place that read `force_zero_scaling` for the mapping (`XWaylandManager` coordinates, `X11Backend` surface scale and client/logical boxes, `XDGOutput` logical size, `MonitorLayoutController`'s unified work area, `MonitorPositionController`'s XWayland row) now asks these.
- `State::xwaylandSizeFor` (with the arrangement, so it is unit tested): the pixel size when the scale is the monitor's own, so 1.6x and other fractional scales keep their exact pixels, else `round(logical × scale)`.
- `PropRefresher::REFRESH_XWAYLAND` on both options calls `refreshScale()`, which does nothing unless a monitor's X11 scale changed.
- `Renderer`: nearest-neighbour for X11 windows only where `surfaceScale() <= monitor scale`.

11 files in `src/`, 97 lines added and 47 removed, and two tests (35 lines).

### Tests

Unit: `MonitorPositionController.xwaylandPositionsUseOneScaleWhenSet` (three monitors at 2x, 1x and 1.5x laid out at X11 scale 2, with and without `force_zero_scaling`) and `xwaylandSizeIsThePixelsAtTheMonitorsOwnScale`. All 855 tests of `hyprland_gtests` pass.

By hand, in a nested Hyprland (a 2560x1600 output at 2x, and beside it a second headless output, 1920x1080 at 1x or 3840x2160 at 1.5x), with an Xlib window, a Qt 6 (xcb) app and a GTK 3 (x11) app at app scale 2, comparing v0.57.2 with `force_zero_scaling = true` against the patch with `xwayland:scale = 2`:

| | v0.57.2 | patched |
|---|---|---|
| a 400x200 (logical at 2x) window opened on the 1x output | 800x400 logical, twice its size | 400x200 |
| the same on the 1.5x output | 534x266 logical | 400x200 |
| moved between outputs | changes size | keeps it |
| on the 2x output | | pixel-identical to v0.57.2 (Xlib, Qt, GTK) |
| a 1-pixel checkerboard on the 2x output | | only black and white: drawn 1:1 |
| clicks at logical +50,+50 and +333,+177 on the 1x and 1.5x outputs | (75,75) and (499,265) X11 px at 1.5x; Qt sees 37.5 and 249.5 | (100,100) and (666,354), the same as on the 2x output; Qt and GTK see 50,50 and 333,177 |
| GTK and Qt menus, a Qt tooltip, an override-redirect popup on the lower output | offset and sized 1.33x (1.5x) or 2x (1x) | the same logical offset and size as on the 2x output |
| X11 layout with 2x + 1.5x at 1280,0 | 2560x1600 + 3840x2160 | 2560x1600 + 5120x2880 |
| `hyprctl eval` setting `xwayland.scale` 0 → 2 → 0 with windows open | | the layout follows, windows keep their logical size and take clicks at the right place |

### Costs and limits

- **Fullscreen on a lower-scale monitor** renders more pixels than the monitor has and shrinks them: 5120x2880 for a 3840x2160 1.5x monitor at scale 2, 3840x2160 for a 1080p 1x one. Direct scanout does not happen there, the buffer not being the mode's size. That is the price of one X11 scale, and the reason the option is off by default.
- **XWayland's emulated modes** (an X11 game setting its own resolution through RandR) are `xwayland-emulated-modes.patch`'s, below.
- **The X11 cursor size** is left as it is.
- **An app open through a change** of the scale is reconfigured to its logical size at the new scale; whether it redraws at the new app scale is the toolkit's matter (GTK follows XSETTINGS at once, Qt does not).

## Wiki

In the `xwayland` section of the variables page, after `force_zero_scaling`:

| name | description | type | default |
|---|---|---|---|
| scale | The scale X11 windows draw at on every monitor: 1:1 on monitors of that scale, scaled to the logical size on the others. Set your X11 apps' scale (e.g. `Xft.dpi`, `GDK_SCALE`) to the same number. 0 leaves it to `force_zero_scaling`. | float | 0 |

And in the XWayland page's HiDPI part:

> With monitors of different scales, set `xwayland:scale` to the largest scale, rounded up, and your X11 apps' scale to the same: they are sharp on the monitors of that scale and the same size as Wayland apps on the others, shrunk there.

# Release binds whose modifier is let go first

`release-bind.patch`, a pull request of its own. The AI policy and the rebase on main above apply to it too.

## Title

keybinds: fire a release bind when its modifier is let go before its key

## Description

A release bind such as `SUPER + D` (`{ release = true }`) does not fire when SUPER is let go before D, however long D was held. Letting go of the modifier first is an ordinary way to end a hold, so a hold-to-talk or hold-to-show bind sometimes never ends.

After any input is let go, `shadowBinds()` shadows every single-key release bind that a still-held input would match. The D still held matches `SUPER + D`'s own release bind, so when D is let go, the bind is shadowed.

That shadowing is meant for an input held around another bind: ALT_L held, `ALT + P` pressed and let go, and ALT_L's own release bind must not fire (`modifierReleaseBindShadowing`). There the input held was pressed before the one let go. An input pressed after it is the other case: the input let go was its modifier. With this change, inputs pressed after the one let go no longer shadow release binds. The pressed list is in the order of the presses, so they are the inputs at the released input's place in it and after.

### Tests

- hyprtester: `releaseBindAfterItsModifierIsReleased` binds `SUPER + K` on release, then lets go of K first and of SUPER first. Each fires once. On v0.57.2 the second does not fire.
- `modifierReleaseBindShadowing`, `modifierReleaseBindAfterScroll` and `mouseReleaseBindShadowing` still pass, and so does the rest of `keybinds.cpp`. Only `keybinds` itself failed here, because it spawns kitty and kitty is not installed.
- All 859 tests of `hyprland_gtests` pass.
- By hand, in a nested Hyprland with `SUPER + D` bound on press and on release, five ways of pressing it all gave one press and one release: held with D let go first, held with SUPER let go first, tapped either way, and both let go within 5 ms. v0.57.2 lost the release in three of the five, each time SUPER was let go first.

# X11 games fullscreen at the resolution they set

`xwayland-emulated-modes.patch`, a pull request of its own. The AI policy and the rebase on main above apply to it too. It asks `xwaylandSize()`, which `xwayland:scale` adds; without that pull request, the size of a monitor in X11 coordinates is `force_zero_scaling ? m_transformedSize : m_size`.

## Title

xwayland: fullscreen a game at the resolution it set through RandR

## Description

An X11 game that sets its own resolution through RandR (exclusive fullscreen: SDL's `SDL_SetWindowFullscreenMode`, Wine) gets no real mode under XWayland. XWayland tells that client alone that the monitor has the mode, and when the client's window is at the monitor's origin and of that size, scales it up to the whole monitor with `wp_viewport`, input included. It names the modes it emulates in the client's windows' `_XWAYLAND_RANDR_EMU_MONITOR_RECTS` (x, y, width, height per monitor, in X11 coordinates), for the window manager to size a fullscreen window by. Mutter and KWin read it.

Hyprland did not, and fullscreened such a window at the monitor's own size: the game drew every pixel of the monitor whatever resolution it was set to, and XWayland never scaled it. Minecraft set to 1280x720 on a 3840x2400 panel (scale 1.6, `force_zero_scaling`, X11 at 2x) drew 4800x3000, 15.6 times the pixels it asked for.

The XWM now reads the property, at map and as it changes, and a window that Hyprland gives the whole of a monitor, as fullscreen does, is configured at the size its client set for that monitor. A change of mode while fullscreen is followed at once. A window whose client set no mode, or that does not cover the monitor, is configured as before.

### Tests

- Unit: `X11EmulatedMode.fullscreenGetsTheModeTheClientSet` and `otherBoxesKeepTheirSize`. All 857 tests of `hyprland_gtests` pass.
- In a nested Hyprland (a 3840x2400 output at 1.6, X11 at 2x with `xwayland:scale`), an SDL3 game on X11 set to exclusive 1280x720: without the patch its window is configured 4800x3000; with it 1280x720, and a picture of the output shows XWayland scaling it to the whole output. 1440x1080 changed to 1280x720 while fullscreen is followed; the output's own mode still gives 4800x3000. A windowed game is unchanged.
- The game's frames in 13 s, drawing a flat picture with vsync off on an Intel GPU, at 1280x720: 3247 to 4005 without the patch, 55799 to 60178 with it.

### Costs and limits

- **The mouse is slower in the game**, as on GNOME and KDE: XWayland scales the pointer's motion by the mode, 1280/4800 here.
- **Direct scanout** does not happen for the scaled window; compositing a 1280x720 buffer costs less than the 4800x3000 one it replaces.

# A pointer motion no mouse made comes with a zero relative motion

`xwayland-relative-motion.patch`, a pull request of its own. The AI policy and the rebase on main above apply to it too.

## Title

xwayland: send a zero relative motion with a pointer motion no mouse made

## Description

XWayland posts a `wl_pointer.motion` whose frame has no `zwp_relative_pointer_v1` motion on an absolute pointer device of its own (`xwayland-pointer`, Abs X and Abs Y), and every other motion on its relative device (`xwayland-relative-pointer`). The X server switches the core pointer's valuators to those of the device that sent last. Hyprland sends motions without a relative one when no mouse moved: a window mapped, tiled or fullscreened under the pointer, a warp, a constraint's cursor hint, an absolute device.

SDL before 3.4.16 reads the core pointer's axes once, at the first raw motion it sees (3.4.16 follows `XI_DeviceChanged`). A game whose window is placed under a still pointer reads the absolute device's axes, and from then on takes each relative raw motion for a position: the first motion of the mouse jumps by the pointer's position, each later one moves by the difference between two motions, and a turned view twitches and comes back. Minecraft 26.3 ships SDL 3.4.14 (LWJGL 3.4.3), and its camera would not turn.

Hyprland now sends XWayland a zero relative motion with a pointer motion that had none in its frame, so XWayland posts every motion on its relative device. The position is the same, the raw motion is zero, and the core pointer's axes stay relative. A mouse's motions are sent as before, and Wayland clients get nothing new. Hyprland already pairs a constraint's warp with a zero relative motion.

### Tests

In a nested Hyprland, an SDL3 game on X11 with SDL 3.4.14, windowed, taking the mouse as Minecraft does (warp to the middle, relative mode) after its window was placed under the pointer, then 300 pixels of mouse motion:

| | without | patched |
|---|---|---|
| relative motion the game got | -2390 in one event, then nothing | 300 |
| raw motions from XWayland's absolute device | 1 of 61 | 0 of 61 |

SDL 3.4.20 gets 300 both ways. Exclusive fullscreen and the menu's cursor are unchanged. All 857 tests of `hyprland_gtests` pass.

### Costs and limits

- **No raw motion for an absolute device's motion** reaches X11 clients: it comes as a zero relative motion. Under a pointer lock Hyprland sends no absolute motion anyway.
- **Mutter and KWin** were not tried; they send motions without a relative one in the same cases, so the same games are likely to break there.

# Group bar gradients from textures one pixel wide

`groupbar-gradient-column.patch`, a pull request of its own. The AI policy and the rebase on main above apply to it too.

## Title

groupbar: render the gradient textures one pixel wide

## Description

With `group:groupbar:gradients` on, `refreshGroupBarGradients()` renders four textures, one for each of `col.active`, `col.inactive`, `col.locked_active` and `col.locked_inactive`, at the size of the focused monitor. The gradient is linear from `(0, 0)` to `(0, height)`, so every column of a texture is the same, and the whole texture is stretched over each tab's box. A texture one pixel wide and as tall draws the same pixels.

A monitor-sized RGBA texture is 35 MiB at 3840x2400, so the four take 140 MiB of graphics memory (160 MiB on Intel, where Mesa rounds each up to 40 MiB). They are made at every config load that touches the group bar's colours and kept, whether or not any window is grouped; a reload frees them and makes them again. One column of 2400 pixels is 9.4 KiB.

The height is left as it was, so a tab samples the gradient exactly as before.

### Tests

In a nested Hyprland (a 3840x2400 output at scale 1.6, `gradients = true`, Mesa's iris on Intel Tiger Lake), the render node's `drm-total-system0` in the compositor's DRM fdinfo:

| | v0.57.2 | patched |
|---|---|---|
| no windows, three runs | 607.6, 607.6, 609.6 MiB | 375.2, 375.2, 375.1 MiB |
| two windows in a group | 850.0 MiB | 697.8 MiB |

A screenshot of the two grouped windows is identical before and after, every pixel of the tabs included (the only pixels that differ are a clock's minute in a panel). Nothing changes with `gradients = false`.

# A stencil texture without a depth buffer

`stencil-without-depth.patch`, a pull request of its own. The AI policy and the rebase on main above apply to it too.

## Title

gl: a stencil-only texture for the monitor stencil on Mesa's iris

## Description

Each monitor has one stencil texture (`CMonitorResources::m_stencilTex`), attached to its blur framebuffer and its work buffers; `renderTextureWithBlur()` draws through it when a surface's `discardMode` needs it (`ignore_alpha` on a layer, blurred popups, input methods). `CGLFramebuffer::internalAlloc()` makes it `GL_DEPTH24_STENCIL8` and attaches it at `GL_DEPTH_STENCIL_ATTACHMENT`, then turns depth testing off: the depth half is never read or written. Mesa's iris stores depth and stencil apart, so the unused depth part was 48 MiB a monitor at 3840x2400 on Intel.

GLES 3.2 has stencil-only textures (`GL_STENCIL_INDEX8`), but a driver may still refuse one as a framebuffer attachment (`GL_FRAMEBUFFER_UNSUPPORTED` is allowed for any combination), and `internalAlloc()` asserts that the framebuffer is complete: a driver that refused it would abort Hyprland at its first framebuffer. So the stencil-only texture is used only where it was measured:

- on a GLES 3.2 context whose EGL display's driver (`EGL_MESA_query_driver`, `eglGetDisplayDriverName`) is `iris`, decided once, at the first framebuffer with a stencil;
- with `GL_NEAREST` filters, as it has no mipmaps for the default minification filter;
- and if a framebuffer with it is not complete, it is detached, the stock `GL_DEPTH24_STENCIL8` texture attached in its place, the GL error cleared and a warning logged, and every framebuffer after it gets the stock texture too, instead of the assertion.

Every other driver (and iris without `EGL_MESA_query_driver`) takes the stock path, unchanged. The detach and the `glInvalidateFramebuffer` calls name `GL_DEPTH_STENCIL_ATTACHMENT`, which covers a stencil-only attachment too.

### Tests

In a nested Hyprland (a 3840x2400 output at scale 1.6, Mesa 26.3's iris on Intel Tiger Lake, GLES 3.2), the render node's `drm-total-system0` in the compositor's DRM fdinfo:

| | v0.57.2 (with the group bar patch) | patched |
|---|---|---|
| at rest | 375.2, 375.2 MiB | 321.1, 321.2, 321.0, 321.2, 361.1 MiB |
| `layerrule = blur` and `ignore_alpha` on every layer | 455.3 MiB | 401.4 MiB |

(The 40 MiB in one run is a buffer of Mesa's, there or not by timing.) The log says `Framebuffer stencil: stencil-only (EGL driver iris)`. With blur and `ignore_alpha` on every layer, so that blur draws through the stencil, fifteen screenshots of each (a desktop with a panel, menus, full-screen overlays, the lock screen's preview) are the same before and after: the only pixels more than one level of 255 apart are a clock's minute.

The fallback, forced in a test build that made the stencil-only texture 0x0: the log says `Framebuffer "Monitor WAYLAND-1 blur FB": a stencil-only texture made it incomplete (FB status: 36054, GL Error: 0x0), depth and stencil from now on`, Hyprland goes on instead of aborting, it uses 455.4 MiB with blur on every layer (as v0.57.2), and its screenshots are within one level of 255 of v0.57.2's.

On zink over Intel's Vulkan driver (`MESA_LOADER_DRIVER_OVERRIDE=zink`), the log says `Framebuffer stencil: depth and stencil (EGL driver zink)`, and the desktop draws as before. Other drivers were not run; they take the stock path.

# A window is opaque when its opaque region covers the surface

`opaque-region-surface-size.patch`, a pull request of its own. The AI policy and the rebase on main above apply to it too.

## Title

window: hold the opaque region against the surface size, not the buffer size

## Description

`CWindowPresentation::opaque()` counts a window as opaque when its texture's format has no alpha, or when the extents of the solitary surface's opaque region reach `m_current.bufferSize` (the line carries a `TODO: this is wrong`). `wl_surface.set_opaque_region` is in surface-local coordinates and `bufferSize` is in pixels, so with a buffer scale above 1, or a viewport that shrinks the buffer, the extents fall short of it: at a scale above 1, a window that draws in a format with alpha and marks all of itself opaque, as Chrome and mpv do, is not opaque.

Solitary needs the fullscreen window to be opaque, and direct scanout needs solitary, so at a fractional scale a fullscreen video is composited every frame however `render:direct_scanout` is set: `hyprctl monitors` gives `solitaryBlockedBy: OPAQUE`.

The region is now held against `m_current.size`, the surface's own size (the viewport's destination, or the buffer over its scale), and it must contain the whole surface, not only span it, so a region with a hole is not opaque (the old extents test took one for opaque). The X11 path and the format test are unchanged. Three other places read the same function, and now treat such a window at any scale as they already did at scale 1 or for a format without alpha: no blur behind it (`CWindow`'s `DONT_BLUR`) or behind its fade-out (`WindowFadeout`), and its surface drawn without blending when it has no rounding (`ElementRenderer`'s `CANDISABLEBLEND`). A client that marks pixels opaque that are not is drawn as if over black, as at scale 1.

### Tests

In a nested Hyprland (a 3840x2400 output at scale 1.6, `render:direct_scanout = 1`, Mesa's iris on Intel Tiger Lake), `hyprctl monitors -j` for a fullscreen window:

| | v0.57.2 | patched |
|---|---|---|
| an ARGB8888 window marked opaque all over, through a viewport at the display's pixels | `solitaryBlockedBy: OPAQUE` | solitary |
| the same at buffer scale 2 | `solitaryBlockedBy: OPAQUE` | solitary |
| mpv 0.42 (VA-API) | `OPAQUE` | solitary (`NOTIFICATION` only while Hyprland's start notice shows) |
| Chrome 158 (on a 1280x720 output at 1.6, the size this nested Hyprland keeps) | `OPAQUE` | solitary, `directScanoutTo` set |

The first two are Nova's `tools/scanout-check`, a small Wayland client with a shared-memory buffer, so direct scanout itself stays blocked there (`SURFACE`); Chrome's dmabuf is taken for direct scanout. Chrome at a GTK `text-scaling-factor` other than 1 is solitary too, but draws a buffer a pixel or two larger than the output (its device scale is the output's times the text scale, rounded), so direct scanout stays blocked by `TRANSFORM`, as it should.

On the ThinkPad P1's own panel at 1.6, with v0.57.2 (on battery, Intel Tiger Lake GT1, 30 s averages), Chrome playing YouTube fullscreen at 3840x2160, 60 fps, AV1, decoded by VA-API, kept Hyprland's render engine 61% busy (Chrome's own 24%, its video engine 31%); the same video in a window at 1280x720 kept it 9%. The power saved with the patch on that panel has not been measured yet.

# Direct scanout keeps the format Hyprland draws in

`scanout-format.patch`, a pull request of its own. The AI policy and the rebase on main above apply to it too. On main it meets 98b642e1 ("update swapchain when leaving DS to avoid short flickers"), which calls `m_state.updateSwapchain()` in `handleDSleave()`; this patch keeps that call and makes it a no-op where the swapchain no longer changes. Drop `m_prevDrmFormat` from `Monitor.hpp` in the pull request: nothing reads it now (Nova's patch leaves it, for plugins built against the header).

## Title

monitor: keep the swapchain's format through a direct scanout

## Description

To send a fullscreen window's buffer to the display, `attemptDirectScanout()` set `m_drmFormat` to the buffer's format, and `handleDSleave()` set it back. `m_drmFormat` is also the format `CMonitorState::updateSwapchain()` makes the swapchain in, and the one `resources()` keys the render resources on (through the output state's format). So each time a window in another format than the monitor's went to the display and came back, the swapchain was made again twice, three new buffers each time (about 105 MiB at 3840x2400), and the render resources with it. Chrome draws in ABGR8888, so on an XRGB8888 monitor this is every fullscreen video.

The first frame after the scanout was drawn into a buffer of the scanout's format; its commit made the swapchain again, and `ensureBufferPresent()` put a new buffer, never drawn, in its place. The next two frames got the whole monitor's damage; the third new buffer, reporting an age of 3 like every buffer of aquamarine's swapchain, got only what the last two had changed, and its turn showed black everywhere else: around the windows, every third frame, until the whole monitor was damaged again.

`m_drmFormat` now stays the format Hyprland draws in; only the output state's format follows the scanout, for the commits that show the buffer, and is set back when it differs (aquamarine takes any format set, even the same one, for a modeset, so the rollback that set it unconditionally made the next commit one). On a DRM output of the primary GPU the swapchain keeps `m_drmFormat`, and the first frame after a scanout goes to a buffer that already holds a frame. On a secondary GPU's output aquamarine blits a scanout's buffer into one in the swapchain's format, and the Wayland backend makes the swapchain again in each commit's format, so there the swapchain takes the state's format as before, and is made again in the monitor's before the next frame wherever the format is set back. `ensureBufferPresent()` checks the attached buffer against the format being committed. A monitor rule applied during a scanout no longer leaves Hyprland drawing in the scanout's format afterwards (`applyMonitorRule()` read `m_drmFormat` as its initial format).

The render-lifecycle tests (`tests/protocols/DMABUF.cpp`) make a monitor by hand and set the format on its output's state alone. With `resources()` keyed on `m_drmFormat`, that left their monitor's render resources with no format, and three of them failed. They now set `m_drmFormat` with the output's format, as `applyMonitorRule()` and `trySetFormat()` do.

### Tests

- **On the ThinkPad P1's own panel**: Intel Tiger Lake, 3840x2400 at 1.6, eDP, `render:direct_scanout = 1`. With v0.57.2, every fullscreen video in Chrome logged three `GBM: Allocated a new buffer … AB24`, `Swapchain: Reconfigured … AB24` and `drm: Modesetting eDP-1` as it went to the display, and the same in XR24 as it came back. Closing the video, or switching workspace away from it, flashed black around the windows. With the patch (Nova's 1.6, from 2026-11-25): nothing flashes on closing a fullscreen video or switching away from it, and `hyprland.log` has the swapchain made at login only.
- **In a nested Hyprland** (Nova's `tools/scanout-check`, 3840x2400 at 1.6): a fullscreen window in a linear GBM buffer in ABGR8888 goes to direct scanout (`directScanoutTo`), leaves when closed, and a second one goes again. This covers the changed paths but not the black frames: the nested display's swapchain follows the state's format, as before.
- **`hyprland_gtests`**: all 853 cases pass on v0.57.2, and all 861 with Nova's seventeen patches. Without the change to `tests/protocols/DMABUF.cpp`, three `CRenderLifecycleTest` cases fail: `IsolatedBeginUsesFullTargetDamageAndPreservesMonitorResources`, `ExplicitSceneBeginRoutesPreblurAndAllScratchWithoutChangingMonitorState` and `WorkBufferRoutingDetachesOnlyIsolatedBorrowersFromActualPools`.

# A frame without effects drawn straight into the display's buffer

`draw-straight.patch`, a pull request of its own. The AI policy and the rebase on main above apply to it too, and so does the wiki: it adds `render:draw_straight`.

## Title

render: draw frames that need no effect straight into the output buffer

## Description

`CHyprOpenGLImpl::begin()` binds a work buffer for every frame, and `end()` copies the damaged part of it into the output's buffer. The work buffer is what blur, the screen shader, final colour management, zoom, monitor transforms, mirrors and captures need; a frame with none of them pays a read and a write of every damaged pixel for nothing. Measured on an Intel Tiger Lake iGPU at 3840x2400 and scale 1.6, held at 800 MHz on battery, with a window playing a 2160p60 video (Hyprland's render-engine time from its DRM client's fdinfo, nested): 6.4 ms of GPU time per frame with the copy, 4.0 ms without, 38% of the render engine against 23%.

Before the pass is drawn, `CHyprGLRenderer::endRender()` asks `canDrawStraight()`, which holds when `end()`'s copy would be a plain copy: a normal frame, the monitor not transformed, not zoomed, no screen shader, not FP16 and with the work buffer's image description, no mirrors, nothing captured (`needsACopyFB()`, `needsUnmodifiedCopy()`); and the pass only draws (`CRenderPass::drawsOnly()`): surface, texture, rect, border, shadow, inner glow and hint elements, and backdrop scopes, which only act for live blur; no element needing live or precomputed blur; and a clear element among them. Then `drawStraight()` binds the output buffer, giving it the work buffer's image description for the frame (`getConvertedColor()`, shadows and `renderTexture()` read it from the current framebuffer); `endRender()` gives the buffer its own back after the pass, for `end()`'s final colour management in frames that are copied. It clears `offloadedFramebuffer`, so `end()` has nothing to copy, as after `beginSimple()`, and resets the zoom camera as `end()` does at zoom 1.

The output buffer holds a frame from two or three frames ago where the work buffer was cleared to transparent black, so a pixel the pass leaves undrawn must not show what it held. `simplify()` trims the clear and every element behind an opaque region, and that region is rounded twice (to logical pixels in `boundingBox()`, then to the monitor's), so it can claim a pixel along an element's edge that the element does not cover; in the work buffer that pixel stays transparent black. When drawing straight, `simplify()` collects a band along the edges of each opaque region it occludes with, as wide as the rounding can reach (`ceil(scale / 2 + 1)` pixels), and `render()` clears it to transparent black before the elements are drawn. That band cost about 0.1 ms per frame in the measurement above; clearing all of the damage instead cost 1.3 ms.

`render:draw_straight` (bool, default true) turns it off.

### Tests

- **In a nested Hyprland** (Nova's `tools/straight-check`, 3840x2400 at 1.6, animations on): two terminals, one printing late, the focus moved between them, then a third see-through and blurred, then closed, then a workspace switch and back. The display's picture, taken from the parent compositor with grim, is the same byte for byte with the option off and on after each step; with it on, frames are drawn straight while nothing is blurred (275 of them in one run) and none while the blurred terminal is open.
- `tools/scanout-check` still passes: direct scanout is unaffected.

## The wiki's text

`render:draw_straight` | Draw a frame that needs no effect (blur, screen shader, zoom, capture, mirror, colour conversion) straight into the monitor's buffer instead of copying it there from a work buffer. Saves a copy of the damaged area each frame. | bool | true

# A closing window's blur as strong as its fade

`fadeout-blur-like-window.patch`, a pull request of its own. The AI policy and the rebase on main above apply to it too. On main, the blur's corners are a radius for each corner (`Math::SCornerRadii`, 9faf58e5, "window: carry corner radii through presentation"), scaled by the monitor: the corner part has to be made again there, each radius as `renderWindow()` has it, one less and scaled with the snapshot. Nova applies it after `close-snapshot-before-unmap.patch`, which main has: without that, a terminal's close holds no contents to fade with its blur.

## Title

fadeout: draw a closing window's blur as strong as its fade

## Description

An opening window's blur is drawn as strong as its fade (`IElementRenderer::drawSurface()` passes the fade alpha as `blurA`, and `decoration:blur:ignore_opacity`, on by default, keeps the window's own opacity out of it), but a closing one's was the square root of it (`CWindowFadeout::effects()`): at a fade of a quarter, half a blur under a quarter of the window. The blur outlasted the window's contents and border, and at the end of every close a blurred box stood where the window had been. It is now the fade alpha, so a window closes as it opened, its contents, border and blur together.

The blur's corners were the window's rounding in logical pixels on a box in the monitor's: at a scale of 1.6, 8 pixels where the window's are 11. They are now the window's as `IHyprRenderer::renderWindow()` has them, its rounding in the monitor's pixels, truncated, one less as `drawSurface()` draws the surface's, and scaled with the snapshot as it shrinks.

The blur stays a live one of what is under the closing window. A tile closing beside another shows that neighbour, growing into its place, blurred through it, as any see-through window shows what is behind it. The precomputed blur the tile showed while open (`decoration:blur:new_optimizations`) is of what is under every window: over the neighbour, it puts the wallpaper through an opaque window: in Nova's `tools/close-check` below, 73 of 255 of a green wallpaper's green through an opaque blue window at a fade of 0.48, where a blur of the wallpaper as strong as the fade predicts 73.

### Tests

In a nested Hyprland (a headless labwc's 1280x720 output at scale 1.6, Mesa's iris on Intel Tiger Lake), every frame recorded from labwc with wlr-screencopy (`copy_with_damage`, 60 a second), a see-through terminal (foot, `alpha=0.85`, `blur=yes`) closed alone, beside another and floating, and an opaque one, all on v0.57.2 with cdf50901's snapshot backported: without the patch, a blurred box at the square root of the fade stays after the contents and border have faded; with it, the blur goes with them.

Nova's `tools/close-check` measures it: a see-through terminal floating over a checkerboard of characters, its close slowed to two seconds, pictured halfway. Of the checkerboard behind, the blur left what a blur at 0.70 of full strength leaves, at a fade of 0.50 (the square root, 0.71); with the patch, the blur is as strong as the fade. It also closes a see-through tile beside an opaque blue one over a green wallpaper: no green may show through the blue window as the closing tile fades over it.

# A window closing from fullscreen fades from its own place

`fadeout-fullscreen-place.patch`, a pull request of its own, after cdf50901 (which takes the close snapshot on `preUnmap`, while the window is still fullscreen). The AI policy and the rebase on main above apply to it too. On main, `CWindow::unmapWindow()` and `CWindowFadeout::create()` have changed with the window transactions of cdf50901 (the fade-out waits for the neighbours' new geometry): the patch's changes to both have to be made again there.

## Title

window: fade a window closing from fullscreen from its own place

## Description

A window's close snapshot is taken before `CWindow::unmapWindow()` takes it out of fullscreen: on `preUnmap`, for a client that unmaps by committing no buffer, as foot does. The fade-out, `CWindowFadeout::create()`, read the window's place and corners after that: it started from the window's place then (already the tile it was leaving fullscreen for, with animations off), shrank towards that tile, and drew its blur with rounded corners under a snapshot with square ones.

The snapshots now keep the window's box and fullscreen mode with them, and a fade-out from fullscreen or maximized starts from that box, its path (the `windowsOut` style) moved onto it from the window's new goal, with no corners when the window was fullscreen.

`unmapWindow()` takes the snapshots in one place for both ways of unmapping, before the window leaves fullscreen, and goes on with none rather than read an empty optional (`SNAPSHOTS->monitor`); `destroyWindow()` drops snapshots not yet used.

### Tests

In the same nested Hyprland, a see-through blue terminal beside another, made fullscreen and closed with SUPER + W, every frame recorded: without the patch, the closing picture's centre went from 639 to 527 pixels in two frames, towards the tile; with it, the picture shrinks about the monitor's centre (640, 360) until it has faded.

# A window's blur through the stencil only where it leaves a pixel out

`blur-stencil-when-needed.patch`, a pull request of its own. The AI policy and the rebase on main above apply to it too.

## Title

render: skip the blur stencil when it would leave no pixel out

## Description

`renderTextureWithBlurInternal()` draws a window into the stencil before its blurred background, so that the blur is left out where the window discards (`DISCARD_ALPHA`) or draws opaque (`DISCARD_OPAQUE`, the default for every window). A window drawn at an alpha below 1 has no pixel with `pixColor.a * alpha == 1.0`: with `DISCARD_OPAQUE` alone its stencil holds every pixel the blur pass draws, and the blur is the same without it. `blurNeedsStencil()` now says when the stencil is needed, and such a window (a see-through terminal, any window fading) skips the full-monitor clear, the pass into the stencil and the test. Where the stencil is drawn, the clear is scissored to the window's box (two pixels wider), the only part drawn and tested, except in a pass with render modifications (`renderModif` enabled with modifications, as a plugin's overview sets), which move or scale where the box is drawn: there the whole stencil is cleared, as before.

### Tests

In a nested Hyprland (3840x2400 at 1.6 on an Intel Tiger Lake iGPU, Mesa's iris), three see-through blurred terminals tiled, one made fullscreen and back, one floated: the parent compositor's picture (grim) is the same, pixel for pixel, with and without the patch. (Runs without it differ among themselves by a line two pixels high along a tile's edge, as frames redraw it or not; the pictures with it match one of those runs.) Nova's `tools/straight-check` draws a blurred tile at an opacity of 1, through the stencil, among its steps, and its picture is the same byte for byte drawn straight, copied, and with `precomputed-blur-opaque.patch` off. On iris the GPU time this saves alone is within the noise, as it clears a stencil fast; it lets the frame be drawn straight into the output buffer (`draw-straight-precomputed-blur.patch`), whose framebuffer has no stencil.

# A window over the precomputed blur counted as opaque

`precomputed-blur-opaque.patch`, a pull request of its own, after the one above (it needs nothing of it). The AI policy and the rebase on main above apply to it too.

## Title

pass: treat a window over the precomputed blur at full strength as opaque

## Description

With `new_optimizations`, a tile's blur is the monitor's precomputed one, drawn first under the window over all of its box but its rounded corners, or over the `ext-background-effect-v1` region it asked for (foot asks for one, unbounded) within the box, and opaque there, as the scene it was blurred from. `CRenderPass::simplify()` did not know, and the clear, the wallpaper and the bottom layers were drawn under every see-through tile in every frame, then covered. `CSurfacePassElement::precomputedBlurRegion()` gives that region: the box less a square at each corner as wide as the rounding (`m_data.rounding` is in monitor pixels and the box in logical ones, so divided by the scale, plus one for the antialiased edge), and a pixel in from the edges of an asked-for region that leaves part of the box out. It does for the main surface of a window (not a layer: `ignore_alpha` may leave pixels out of a layer's blur) whose precomputed blur is current (`!m_blurFBDirty`; a pre-blur frame disables simplification anyway), of the monitor's own scene (not `readOnlyEffects()`), drawn as it is (no clip box, transformer or visible region), on its own (not with `render:use_shader_blur_blend` or `decoration:blur:proportional`, where blur and window together need not be opaque) and at full strength (`blurA * overallA`, with the window's alpha unless `decoration:blur:ignore_opacity`). `simplify()` adds it to the element's opaque region, except in a pass with renderer hints (a workspace drawn translated or scaled), where the blur is drawn unmodified; `opaqueRegion()` is unchanged. A trace log names each one counted. `render:occlude_precomputed_blur` (bool, default true) turns it off, to compare pictures or rule it out.

### Tests

- **Nova's `tools/straight-check`** plays one scene three times in a nested Hyprland (3840x2400 at 1.6), over a checkerboard on the background layer so that a pixel left undrawn shows: with `render:draw_straight` off, on, and on with `render:occlude_precomputed_blur` off. Tiles open, print, float and close, a workspace switch, a blurred tile at an opacity of 1, a special workspace shown over the tiles and hidden, a see-through tile with a popup, a resize, fullscreen and back, a group, and a tile pictured halfway through a fade slowed to ten seconds (a curve flat in its middle, so that two plays picture the same alpha). After each step the parent compositor's picture (grim) is the same byte for byte in the three plays, and the trace shows tiles counted in every step that has one, and none with the option off. A last step turns on `render:use_shader_blur_blend`, then `decoration:blur:proportional`, as a see-through tile redraws, and the trace must count nothing under either and tiles again with neither. A build that counts the corners as covered fails eight of the steps, by up to 192 levels; one that counts a fading window's blur as at full strength fails the fade, by 63; one without the guard for the two options counts tiles under both.
- Over see-through blurred foot tiles in window animations (an Intel Tiger Lake iGPU at 3840x2400 and 1.6, one channel of DDR4-3200, GL timer queries, medians of four runs), with `draw-straight-precomputed-blur.patch` below: 6.8 ms of GPU time a frame on average instead of 8.1. In a frame of a tile swap, the clear took 0.1 ms instead of 1.0 and the wallpaper and bottom layers 0.2 ms instead of 2.0.

## The wiki's text

`render:occlude_precomputed_blur` | Skip drawing what is under a window that its precomputed blur covers at full strength, as under an opaque window. Off, everything under is drawn, as before. | bool | true

# A frame with a precomputed blur drawn straight

`draw-straight-precomputed-blur.patch`, after `draw-straight.patch` and `blur-stencil-when-needed.patch`, whose `blurNeedsStencil()` it uses. The AI policy and the rebase on main above apply to it too.

## Title

render: draw frames with precomputed blur straight into the output buffer

## Description

`CRenderPass::drawsOnly()` refused any element needing blur. A precomputed blur is sampled from the monitor's blur framebuffer, not from the scene, so a frame with one needs nothing of the work buffer, except the stencil, which the output buffer's framebuffer does not have. It now lets through surface elements over a precomputed blur that draw it without the stencil (`blurNeedsStencil()` false: see-through or fading windows). Frames with a pre-blur element, live blur, other elements needing a precomputed blur, or a window whose blur needs the stencil go through the work buffer as before.

### Tests

Nova's `tools/straight-check`, extended: a blurred see-through tile printing a line is drawn straight, and the picture is the same byte for byte as the one copied from the work buffer, through the steps above; floating, over a live blur, it is not drawn straight. In the same scene, after `blur-stencil-when-needed.patch` alone: 8.3 ms a frame instead of 10.9 (medians of four runs); the copy it saves had been 2.3 ms of each.

# Aquamarine's lines for each input event off with Hyprland's logs

`aquamarine-event-lines.patch`, a pull request of its own (it needs none of the others). The AI policy and the rebase on main above apply to it too.

## Title

log: leave aquamarine's lines for each input event out while logs are off

## Description

Hyprland gives aquamarine a logger connection of its own, at debug level, which `debug:disable_logs` (on by default) does not reach: with Hyprland's own lines off, every debug line of aquamarine's still goes to `hyprland.log`, and into the rolling log. Nearly all of them come for each input event libinput reports, which aquamarine logs at debug (`[libinput] event7 - tap: …`, each touch, tap and palm check on a touchpad, each key and button), and for each cursor buffer it imports (`drm: Cursor buffer imported into KMS`). On a laptop, 12.5 hours of ordinary use made a log of 115,058 lines, in the runtime directory and so in memory: 114,619 of them those two kinds. The other 439 are the record of the session: the startup, input devices added, identified and removed, udev events, connectors, modesets and the session's changes, all a dock, a monitor or a resume problem leaves.

aquamarine 0.16 takes a `logFunction` beside the connection, and uses it instead. Hyprland now gives it one that asks `CLogger::keepAquamarineLine()` and passes what it keeps on to the same connection: every line while the logs are on, under `AQ_TRACE=1`, and until the first frame; with them off, after it, all but those two kinds of debug line (`isAquamarineEventLine()`, in `src/debug/log/AquamarineLines.hpp`). aquamarine logs every line of libinput's but its errors at debug, so libinput's lines about a device (one added, identified, turned away or removed, and input lost) come among those for each event: they are kept, by their words in libinput 1.32 (`LIBINPUT_DEVICE_LINES`). `device removed` is the only record of an input device gone. The connection stays in the options too, so `AQ_TRACE=1` still raises it to trace as before.

### Tests

The log above, replayed through `isAquamarineEventLine()`: 114,619 lines left out, 439 kept, among them every `drm:`, `udev:` and `libinput:` line, every line of libinput's about a device (a USB dongle and a Bluetooth headset removed, the dongle added, the discrete GPU's HDMI audio as it woke) and every warning and error.

In a nested Hyprland (the Wayland backend, as a window of a headless labwc, on an Intel Tiger Lake iGPU) with `debug:disable_time` off, as two outputs are added and removed (`hyprctl output create headless`, `output create wayland`, `output remove`): with `debug:disable_logs` on, as by default, then off, then on with `AQ_TRACE=1`, the same aquamarine lines as without the patch each time, 355 up to the first frame and 66 after it, and its trace lines with `AQ_TRACE`. The time to the first frame is the same within the noise. The nested backend reports no libinput events and imports no cursor buffer, so the lines left out are not in it: before posting, check on the ThinkPad P1 that, after a minute of the touchpad and the cursor over windows, the log has no `[libinput]` line at debug for an event and no `Cursor buffer imported` after the first frame, that plugging a display in or out adds aquamarine's `drm:` lines, and that a USB keyboard unplugged adds libinput's `device removed`.

# Workspaces go back to their display, not to its connector

`workspace-return-by-description.patch`, a pull request of its own (it needs none of the others). The AI policy and the rebase on main above apply to it too.

## Title

workspace: return workspaces to their monitor by its description, not its connector

## Description

When a monitor disconnects, `CMonitorLifecyclePolicy` remembers which workspaces were on it (`m_returnMonitors`) and which one it showed (`m_rememberedActiveWorkspaces`), to hand them back when it connects again. It keys both by the connector's name (the snapshot's `address`, `m_name`). So another monitor plugged into that connector first, a projector where the desk monitor was, gets the desk monitor's workspaces and the one it showed, and the entries are gone: when the desk monitor comes back, its workspaces stay on the projector. A monitor back on another connector (a dock names its outputs anew) gets none.

The snapshot now carries the monitor's description (`m_shortDescription`: make, model and serial, as `monitoraddedv2` gives it), and the policy keeps it beside the connector in both. A workspace goes back to the monitor of its description, on any connector, and a monitor of another description does not take it. Where the monitor that disconnected had no description (no EDID), the connector decides, as before. One that had a description is not taken for a monitor without one on its connector: that is more likely another monitor (a projector behind an extender that sends no EDID) than the same one with its EDID lost, and its workspaces wait for it on the others, where the connector deciding would hand them over and drop their entries. So it does between twins, monitors of the same description (no serial, or the same one), while one is connected as the other connects, or while they are disconnected from different connectors; their descriptions must still match. Which connectors each description disconnected from is kept apart from the workspace entries (`m_departures`), which go when their workspaces are destroyed: so a twin that connects first, with no workspace of its own left, does not take its twin's. Of the workspaces remembered as shown, a monitor gets the latest one of its description, else the latest one of its connector. A monitor disconnecting replaces what it showed before, from any connector where its description tells it apart (a twin's, from its own connector), so an older entry from another connector does not win once the latest one's workspace is destroyed; and it no longer replaces what another monitor showed on that connector.

### Tests

Seven new cases in `tests/state/WorkspaceLifecyclePolicy.cpp`, with its fake context: a projector on the connector the desk monitor left gets a workspace of its own, and the desk monitor back on that connector gets its workspaces and the one it showed, not the projector's; a monitor back on another connector gets its workspaces and the one it showed last, and not one it showed before that, even once the last one is destroyed; twins disconnected from DP-1 and DP-2 get theirs back by connector, and so does a twin back first whose only workspace was destroyed; a monitor that disconnected without a description is known by its connector, and a monitor without one does not take the workspaces of one that disconnected with one. The first three and the last fail without the patch, the twins' two with the description alone deciding, and the eleven cases before pass. Built alone with gtest against the policy, and in Hyprland's own build the five files that include its header. Before posting, run `hyprland_gtests` in a full build and check it on real monitors: unplug one, plug another into the same port, then plug the first back.

# No direct scanout to a second card's display

`direct-scanout-own-card.patch`, a pull request of its own (it needs none of the others; Nova's `scanout-format.patch` uses the same test of a second card's display). The AI policy and the rebase on main above apply to it too.

## Title

monitor: block direct scanout on a secondary GPU's output

## Description

On a laptop whose external ports are wired to the discrete GPU (an NVIDIA card beside an Intel iGPU), Hyprland renders on the iGPU and aquamarine blits each committed buffer for an output of the discrete card (`CDRMBackend::shouldBlit()`). `isDSBlocked()` let a direct scanout through on such an output, so a fullscreen window's own buffer went to the blit in place of a frame Hyprland had drawn. A fullscreen YouTube video in Chrome flashed pink on the NVIDIA card's monitor; with `render:direct_scanout = 0` it was right, and the iGPU's own panel was right either way. `isMultiGPU()` does not tell these outputs apart, as `preferredAllocator()` is the primary allocator on every DRM backend.

`isDSBlocked()` now blocks a scanout on a DRM output whose backend has a primary (`getPrimary()` not expired), with a reason of its own, `DS_BLOCK_MGPU` (the free bit 13, inside `DS_CHECKS_COUNT`), which `hyprctl monitors` names "another card's display", `MGPU` in JSON. The primary GPU's outputs keep their scanout, a single-GPU machine is unchanged, and the blit on the secondary GPU is then of Hyprland's own buffer, as for every frame without a scanout.

### Tests

- Built the two files the patch changes against v0.57.2 with Nova's other patches, and Nova's `tests/unit/packaging/hyprland-direct-scanout.bats` holds the reason's bit to its place in both of `hyprctl`'s lists.
- Before posting, on the ThinkPad P1 with a monitor on a USB-C port (the NVIDIA card's) and `render:direct_scanout = 1`: a fullscreen video in Chrome shows no pink on the monitor, `hyprctl monitors` gives the monitor's `directScanoutBlockedBy` as "another card's display", and the laptop's panel still goes to direct scanout (`tools/scanout-check` on the panel alone, as for `opaque-region-surface-size.patch`).

# A short time slice for the main thread

`short-time-slice.patch`, a pull request of its own (it needs none of the others). The AI policy and the rebase on main above apply to it too.

## Title

init: ask for a short time slice for the main thread

## Description

Hyprland draws on its main thread. While something keeps every CPU busy (a build), that thread wakes for a frame and waits for a CPU behind tasks that run for the kernel's default slice.

Since Linux 6.12, EEVDF reads `sched_attr.sched_runtime` of a `SCHED_OTHER` task as the time slice it asks for: a task with a shorter one is let in sooner when it wakes, with no larger share of the CPU. Any process may ask it for its own threads, without `CAP_SYS_NICE`, and nothing can starve, unlike `SCHED_RR`. An older kernel ignores the field.

The main thread asks for 100 µs, the shortest the kernel takes, once, right after `CCompositor` is made, with `SCHED_FLAG_RESET_ON_FORK`, so that threads and processes started later (Mesa's, `exec`) get the default. A thread at another policy (started under `chrt`) is left alone. `HYPRLAND_NO_SHORT_SLICE=1` turns it off.

### Tests

- A probe that works as a compositor does (a frame every 8.3 ms, 1.5 ms of CPU each), beside a clean `cargo build -j4` on 4 CPUs of a VM (Linux 7.3 with the BORE patch, the probe's cgroup at `cpu.weight` 1000 and the build's at 100), five rounds of 20 s, medians: p99 lateness 2.05 ms with the default slice, 1.08 ms at 500 µs and 1.06 ms at 100 µs; p99.9 2.54, 2.11 and 1.68 ms; the worst frame 4.5, 3.5 and 2.6 ms; the build's CPU time the same. At 500 µs two rounds had frames 8.7 and 21.5 ms late, at 100 µs none over 3.3 ms. Plain EEVDF (BORE off) was not measured.
- Nova's `tests/unit/packaging/hyprland-short-slice.bats` builds `src/init/ShortSlice.hpp` into a probe: the thread that asks gets 100 µs in `/proc/self/task/<tid>/sched`, a thread and a process it starts get the default, and a `SCHED_BATCH` thread keeps its own.
- Built against v0.57.2 with Nova's other patches; a nested Hyprland's main thread has `se.slice` 100000 and its other threads (Mesa's among them) the default, 2000000 on Nova's kernel; with `HYPRLAND_NO_SHORT_SLICE=1`, all of them the default.
