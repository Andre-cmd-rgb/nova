-- ThinkPad X13 Gen 4 with AMD. Every panel Lenovo fits it with is 13.3" at
-- 1920x1200, 170 pixels to the inch.

-- At 1.25 the desktop is 1536x960, 136 to the inch: things are the size they
-- are on the ThinkPad P1 Gen 4i's panel at 2x (141), and close to a 13"
-- MacBook's default. Hyprland's own choice would be 1.5 (1280x800), which
-- makes everything a quarter larger and leaves Nova's windows less room. A rule
-- naming the output wins over the catch-all in ~/.config/hypr/monitors.lua;
-- the scale keys and Settings → Displays still change it, and what is kept
-- there wins over this (docs/hardware/thinkpad-x13-gen4-amd.md).
hl.monitor({ output = "eDP-1", mode = "preferred", position = "auto", scale = 1.25 })

-- Direct scanout (render.direct_scanout, a fullscreen window the display
-- controller reads directly, as on the ThinkPad P1 Gen 4i) stays off here,
-- Hyprland's own default: it was tried only on an Intel GPU, and amdgpu has
-- open reports of black or flickering fullscreen windows with it. To try it
-- on this machine, with the undo: docs/hardware/thinkpad-x13-gen4-amd.md,
-- "To try on the machine", step 5.
