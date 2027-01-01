-- What the screen shows after the login screen's last frame and before the
-- shell's first: one colour, and no pointer alone on it.

local function read(name)
  local file = io.open(nova.state .. "/current/" .. name, "rb")
  local text = file and file:read("a")
  if file then file:close() end
  return text or ""
end

-- Your picture's colour, which the login screen ends in and the console between
-- the two has (src/login/nova-greeter-list): the mean in the head of its small
-- copy (src/theme/src/backdrop.rs). Before there is a copy, the theme's background.
local ground = read("backdrop.ppm"):match("^P6\n#[^\n]*\n# ground #(%x%x%x%x%x%x)\n")
  or ("\n" .. read("theme/colors.toml")):match('\nbackground = "#(%x%x%x%x%x%x)"')
  or "000000"

hl.config({ misc = { background_color = "rgb(" .. ground .. ")" } })

-- The pointer comes with the desktop's picture, or with whatever the shell
-- shows first, and by itself should the shell not come. At login alone, when
-- no display is there yet: a reload leaves it where it is.
if #(hl.get_monitors({ all = true }) or {}) == 0 then
  hl.config({ cursor = { invisible = true } })
  local hidden = true
  local function show()
    if hidden then hl.config({ cursor = { invisible = false } }) end
    hidden = false
  end
  hl.on("layer.opened", function(layer)
    if layer.namespace:match("^nova%-") then show() end
  end)
  hl.on("hyprland.start", function() hl.timer(show, { timeout = 5000, type = "oneshot" }) end)
end
