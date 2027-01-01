-- What Nova's Hyprland runs (nova-session-start passes this file to it).
-- Yours go in ~/.config/nova/hypr, loaded after Nova's own so that they win;
-- ~/.config/hypr belongs to other Hyprland sessions and is never read.

dofile((os.getenv("NOVA_PATH") or "/usr/share/nova") .. "/default/hypr/bootstrap.lua")

require("default.hypr.nova")

for _, name in ipairs({ "monitors", "input", "bindings", "looknfeel", "autostart" }) do
  nova.run_if_present(os.getenv("HOME") .. "/.config/nova/hypr/" .. name .. ".lua")
end

-- Settings switched from the menu (window gaps and the like).
require("default.hypr.toggles")
