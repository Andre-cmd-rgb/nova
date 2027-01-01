-- Nova's Hyprland defaults, required by ~/.config/nova/hypr/hyprland.lua before your
-- own modules. Updates change these; your files stay as you left them.

require("default.hypr.lib")
-- Displays plugged in come up at their best, and their workspaces and
-- arrangement follow them (displays.lua). The rules it goes by are noted from
-- the config's first line (bootstrap.lua), so this may come anywhere.
require("default.hypr.displays")

require("default.hypr.session")
require("default.hypr.autostart")

-- Nova's keyboard shortcuts, in the order of their sections in Settings →
-- Keyboard Shortcuts, with your changes to them from there
-- (~/.config/nova/hypr/shortcuts.lua).
if nova_default_bindings ~= false then
  nova.read_shortcut_changes()
  require("default.hypr.keys.windows")
  require("default.hypr.keys.apps")
  require("default.hypr.keys.capture")
  require("default.hypr.keys.dictation")
  require("default.hypr.keys.desktop")
  require("default.hypr.keys.clipboard")
  require("default.hypr.keys.media")
  nova.section(nil)
end

require("default.hypr.env")
require("default.hypr.look")
require("default.hypr.behavior")
require("default.hypr.input")
require("default.hypr.rules")

-- The theme's borders, last, so a theme wins over the defaults above.
nova.run_if_present(nova.state .. "/current/theme/hyprland.lua")
