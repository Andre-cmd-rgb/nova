-- ThinkPad P1 Gen 4i. The desktop runs on the iGPU (the session pins it in
-- /usr/share/uwsm/env.d/20-nova-thinkpad-p1-gen4i) so the discrete card can be
-- taken off the bus on battery.

-- Video decode and GLX go to the iGPU too. Pointed at the NVIDIA, ordinary apps
-- open the card and hold it awake, and decoding breaks outright once it is off
-- the bus. `nova power run` points both back for one program.
hl.env("LIBVA_DRIVER_NAME", "iHD")
hl.env("__GLX_VENDOR_LIBRARY_NAME", "mesa")

-- A fullscreen window the display controller can read directly skips
-- compositing: no 3840x2400 blit per frame, the largest single thing this GPU
-- does while a video plays. 2 would only engage for surfaces tagged "game"; a
-- video is tagged "video". Hyprland falls back to compositing by itself the
-- moment anything is drawn on top (a notification, the bar, a recorder).
-- At a scale above 1 it takes a window drawn with alpha (Chrome, mpv) only
-- with Nova's Hyprland (opaque-region-surface-size.patch), and only a buffer
-- of the panel's own size: Chrome at a text size other than the default
-- draws a pixel or two more (docs/hardware/thinkpad-p1-gen4i.md, fact 58).
-- A monitor on the NVIDIA card's ports gets none, from Nova's Hyprland itself
-- (direct-scanout-own-card.patch): a window's buffer copied to that card
-- flashed pink there (fact 63).
hl.config({ render = { direct_scanout = 1 } })

-- The 16" 3840x2400 panel at 2x. A rule naming the output wins over the
-- catch-all in ~/.config/hypr/monitors.lua; X11 apps get the same scale, as on
-- every computer (nova-hyprland-x11-scale).
hl.monitor({ output = "eDP-1", mode = "preferred", position = "auto", scale = 2 })
