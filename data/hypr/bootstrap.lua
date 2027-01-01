-- Run first by ~/.config/nova/hypr/hyprland.lua: where the config's modules come
-- from. Yours (hypr.*) are in ~/.config/nova, Nova's (default.hypr.*) in NOVA_PATH,
-- both ahead of Lua's own path. Hyprland starts each load of the config in a
-- new Lua state, so this runs on a clean slate every time.

local nova_path = os.getenv("NOVA_PATH")
if nova_path == nil or nova_path == "" then nova_path = "/usr/share/nova" end
package.path = os.getenv("HOME") .. "/.config/nova/?.lua;" .. nova_path .. "/?.lua;" .. package.path

-- Every display rule the config makes is noted from here on, for
-- displays.lua: a rule of yours for a display counts even where your file
-- makes it before Nova's defaults load.
require("default.hypr.monitor-rules")
