-- What the screen shows after the login screen's last frame and before the
-- shell's first: one colour, and no pointer alone on it.

local function read(name)
  local file = io.open(nova.state .. "/current/" .. name, "rb")
  local text = file and file:read("a")
  if file then file:close() end
  return text or ""
end

-- Your picture's colour, as the login screen showed the picture blurred: the
-- mean of its small copy (src/theme/src/backdrop.rs), by one pixel in 97.
-- Before there is a copy, the theme's background.
local function ground()
  local picture = read("backdrop.ppm")
  local first = picture:match("^P6\n#[^\n]*\n%d+ %d+\n255\n()")
  if not first or first + 2 > #picture then
    return "rgb(" .. (("\n" .. read("theme/colors.toml")):match('\nbackground = "#(%x%x%x%x%x%x)"') or "000000") .. ")"
  end
  local red, green, blue, pixels = 0, 0, 0, 0
  for at = first, #picture - 2, 3 * 97 do
    local r, g, b = picture:byte(at, at + 2)
    red, green, blue, pixels = red + r, green + g, blue + b, pixels + 1
  end
  return ("rgb(%02x%02x%02x)"):format(red // pixels, green // pixels, blue // pixels)
end

hl.config({ misc = { background_color = ground() } })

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
