-- Nova's Hyprland settings: nova-session-start runs Hyprland with this file.
-- Yours go in ~/.config/nova/hypr, loaded after Nova's so that they win.
-- ~/.config/hypr is other Hyprland sessions', and is never read.

dofile((os.getenv("NOVA_PATH") or "/usr/share/nova") .. "/default/hypr/bootstrap.lua")

require("default.hypr.lib")
require("default.hypr.typing")
-- Before any display rule is made: it notes them all.
require("default.hypr.displays")
require("default.hypr.autostart")

-- The shortcuts, in the order Settings lists them, with your changes from there.
nova.read_shortcut_changes()
for _, keys in ipairs({ "windows", "apps", "capture", "desktop", "clipboard", "media" }) do
  require("default.hypr.keys." .. keys)
end
-- There only with nova-dictation.
pcall(require, "default.hypr.keys.dictation")
nova.section(nil)

require("default.hypr.env")
require("default.hypr.look")
require("default.hypr.behavior")
require("default.hypr.login")
require("default.hypr.input")
require("default.hypr.rules")

-- A file that may not be there, or may hold a mistake. Hyprland keeps a
-- mistake to its own file and shows its line on the screen; the rest loads.
pcall(require, "current.theme.hyprland")
for _, name in ipairs({ "monitors", "input", "bindings", "looknfeel", "autostart" }) do
  pcall(require, "hypr." .. name)
end

-- What Settings and the menu switch, last, so that they win over all of it.
require("default.hypr.toggles")
-- Once the keyboard's layout is settled.
require("default.hypr.letters")
