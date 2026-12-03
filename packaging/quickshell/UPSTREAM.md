# Nova's Quickshell patch, offered to Quickshell

`updates-on-stale-request.patch`, for Andre to read, change and post himself, as a pull request to Quickshell (<https://git.outfoxxed.me/quickshell/quickshell>). Nothing here has been posted.

## Before posting

- **Quickshell's rules (`CONTRIBUTING.md`):** the description must be written by the person who posts it, not by an AI, and the change must be posted by a person who understands it and answers for it; accounts that post without a person in the loop are banned. The patch and these notes were made with an AI agent, so what follows is the facts to write it from, not a text to paste. An AI summary may go in a spoiler, as they allow.
- **Their form (`HACKING.md`):** a commit message `scope: what`, here `window: ...`, as the history has for `src/window`; `just fmt`; `just lint-changed`; and a line in `changelog/next.md`, the fix being one a user sees.
- **Against main:** the patch is made on the tag v0.3.2. Check that `ProxyWindowBase::setUpdatesEnabled()` on main still ends in `if (updatesEnabled) this->window->update();`, and build and run the test below on main before opening it.
- **A bug report first** is the other way in: their issue templates, with the steps and the test below.

## The bug

`ProxyWindowBase::setUpdatesEnabled(true)` asks for a frame with `QQuickWindow::update()`, which goes through `QWindow::requestUpdate()`. That returns at once while `QWindowPrivate::updateRequestPending` is set, and on Wayland the flag can stay set for good (Qt 6.12.1):

1. a window draws a frame while the compositor shows nothing of it (a layer under a fullscreen window or an opaque one), so its frame callback does not come;
2. while it waits, the window is asked for a frame (the threaded render loop asks every window when any animation starts): `updateRequestPending` is set, and `QWaylandWindow::requestUpdate()` returns, a callback being due;
3. 100 ms without the callback, and QtWayland counts the window as not exposed;
4. the callback comes when the window shows again, but `QWaylandWindow::doHandleFrameCallback()` delivers a pending request only to a window that was exposed before it; the expose event after it is dropped by the render loop, the window's updates being off.

Every `update()` of that window is then ignored, the one `setUpdatesEnabled(true)` makes included, until something else (a resize, an expose with updates on) draws it. A shell that keeps a still background's updates off and turns them on to draw a change shows the old picture after a fullscreen window closes.

## The change

`setUpdatesEnabled(true)` clears `updateRequestPending` before it calls `update()`. When a request is pending for real (a callback still due to an exposed window), the `update()` right after sets it again and QtWayland delivers it with the callback, as before; at most one frame is asked for twice. `QWindowPrivate` is private API, as `QQuickWindowPrivate` already used there is.

## Test

Nova's `tests/qml/draw-on-change-covered-test.qml` (it uses Nova's `DrawOnChange` gate, which turns `updatesEnabled` on and off; a test for Quickshell would set it by hand): a background layer with its updates off, an opaque top layer (`surfaceFormat.opaque: true`) shown over it, a change drawn under it, an animation started, the opaque layer hidden and the background shown again, then a change. Each step waits for the compositor's frames, counted on a small overlay window that draws itself at each one. Under a headless sway 1.12, Qt 6.12.1: on 0.3.2 the last change is never drawn (no `frameSwapped` in 2 s), every run; patched, it is drawn at once. The same under a nested Hyprland, with a fullscreen window in direct scanout in place of the opaque layer.
