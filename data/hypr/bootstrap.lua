-- Where the config's modules come from: Nova's are default.hypr.*, yours
-- hypr.* in ~/.config/nova, and the tools' and the theme's in Nova's state.

local function setting(name, default)
  local value = os.getenv(name) or ""
  return value ~= "" and value or default
end

local home = os.getenv("HOME")
package.path = table.concat({
  setting("NOVA_PATH", "/usr/share/nova") .. "/?.lua",
  home .. "/.config/nova/?.lua",
  setting("XDG_STATE_HOME", home .. "/.local/state") .. "/nova/?.lua",
  package.path,
}, ";")
