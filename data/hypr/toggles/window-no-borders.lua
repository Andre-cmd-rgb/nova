-- No border round the windows, tiled or floating (Settings → Appearance →
-- Window borders). Only the border's width: the gaps, the rounded corners and
-- the theme's border colours stay as they are, and the shell's own panels,
-- menus and pop-ups draw their frames themselves. No gaps
-- (window-no-gaps.lua) takes the borders away too.
hl.config({
  general = { border_size = 0 },
})
