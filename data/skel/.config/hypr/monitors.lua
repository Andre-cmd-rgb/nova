-- Displays. https://wiki.hypr.land/Configuring/Basics/Monitors/
-- List them, with every mode each supports: hyprctl monitors all

-- Every display at its own resolution, at the best refresh rate it has there,
-- and, one plugged in, at a scale for its size (Nova works "preferred" and
-- "auto" out so: /usr/share/nova/default/hypr/displays.lua).
hl.monitor({ output = "", mode = "preferred", position = "auto", scale = "auto" })

-- One display in particular:
-- hl.monitor({ output = "DP-2", mode = "2560x1440@144", position = "0x0", scale = 1 })

-- Rotated (transform: 1 = 90°, 3 = 270°):
-- hl.monitor({ output = "DP-2", mode = "preferred", position = "auto", scale = 1, transform = 1 })

-- X11 programs take one scale on every display, the largest display's
-- rounded up, shrunk to size on a display of a lower one, and follow it when
-- it changes. Another one:
-- hl.env("NOVA_X11_SCALE", "2")
