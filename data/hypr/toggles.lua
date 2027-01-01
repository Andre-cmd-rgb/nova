-- What Settings, the menu and the keys switched, kept in Nova's state: a
-- toggle that is on is a file (nova-hyprland-toggle copies one of
-- default/hypr/toggles there, other tools write theirs).

require("default.hypr.lib")

local toggles = nova.state .. "/toggles/hypr"
-- Hyprland's require takes a pattern, and loads the files in order of name.
pcall(require, toggles .. "/*.lua")

-- The touchpad turned off (nova-toggle-touchpad). Its name comes from the
-- device, so it is kept as text, never run as Lua.
local touchpad = io.open(toggles .. "/touchpad-disabled-name")
if touchpad then
  local name = touchpad:read("l")
  touchpad:close()
  if name and name ~= "" then hl.device({ name = name, enabled = false }) end
end

-- Every display rule is made now: the displays are put by them.
if nova.displays then nova.displays.settle() end
