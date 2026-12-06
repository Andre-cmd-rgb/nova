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

-- A fullscreen window the display controller can read directly skips
-- compositing (direct scanout), as on the ThinkPad P1 Gen 4i: a fullscreen
-- video then costs the Radeon no frame of its own. The Radeon is the only
-- GPU, so the P1's second-card case (direct-scanout-own-card.patch) cannot
-- arise. Window opacity does not stand in its way: Nova's opacity rules give
-- two values, and a fullscreen window keeps an opacity of 1. Tried at this
-- panel's 1920x1200 and 1.25 in a nested Nova Hyprland, not yet on the
-- machine (docs/hardware/thinkpad-x13-gen4-amd.md, "To try on the machine").
hl.config({ render = { direct_scanout = 1 } })
