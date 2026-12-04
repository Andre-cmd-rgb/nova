-- Displays plugged in and taken away, made to work as they do on a Mac
-- (docs/hardware.md#displays). Nova's defaults require this before anything
-- else makes a display rule, and toggles.lua, the last of the config, calls
-- nova.displays.settle().
--
-- A display that no rule names for itself (in a hardware profile,
-- ~/.config/hypr/monitors.lua or Settings → Displays) goes by the catch-all
-- rule, Nova's `mode = "preferred", position = "auto", scale = "auto"`. Two
-- things of that rule are worked out here instead of by Hyprland:
--
--   * "preferred" is the display's own resolution, at the best refresh rate
--     it has there. Hyprland's "preferred" is the one mode the display names
--     first, at 60 Hz on most high-refresh displays (a Lenovo L27h-4A:
--     2560x1440 at 59.95 Hz, where it also has 99.95), and its "highres" may
--     take a resolution the display only scales down (a TV's 4096x2160).
--   * "auto" scale, for a display plugged in (the laptop's own panel stays
--     Hyprland's and its hardware profile's): one of the scales Settings
--     offers, the nearest to the display's pixel density over 110 to the inch,
--     a desktop display's (136 for one under 18", seen from closer, as a
--     laptop's panel). One that does not say its size (a projector, a TV, a
--     size that cannot be one) is scaled by its lines instead: to 1080 lines
--     or more. Hyprland's own guess, 1, 1.5 or 2 by density, takes a display
--     with no size for a 2x one.
--
-- Each such display gets a rule of its own, the catch-all's with those two
-- worked out, matched by its make, model and serial ("desc:...") as Settings
-- matches it (by its connector where two have the same). Every rule made for
-- a display by name is made again after it, so that those still win. This
-- runs as the config loads, and again for each display plugged in: Hyprland
-- has then shown it at the catch-all's mode for a moment, and switches it.

require("default.hypr.lib")

local displays = {}
nova.displays = displays

-- The rules made this load for one display (by its connector, or "desc:"),
-- in order, and the last catch-all (output ""). Hyprland's own, unwrapped
-- hl.monitor makes the rules worked out here, so they are not among them.
local made = {}
local catch_all = nil
local real_monitor = nil

local function copy(table_)
  local out = {}
  for key, value in pairs(table_) do out[key] = value end
  return out
end

local function record(spec)
  if type(spec) ~= "table" then return end
  if spec.output == nil or spec.output == "" then
    catch_all = copy(spec)
  else
    made[#made + 1] = copy(spec)
  end
end

local function internal(name)
  name = tostring(name or "")
  return name:match("^eDP%-") ~= nil or name:match("^LVDS%-") ~= nil or name:match("^DSI%-") ~= nil
end

-- A display's match in a rule, as Settings (nova monitor) has it: its
-- description, which follows it from one port or dock to the next, unless
-- another display has the same; its connector for the laptop's panel.
function displays.key(display, all)
  local description = display.description or ""
  if internal(display.name) or description == "" then return display.name end
  for _, other in ipairs(all or {}) do
    if other.name ~= display.name and other.description == description then return display.name end
  end
  return "desc:" .. description
end

-- Whether a rule's output names <display>, as Hyprland matches it: the
-- connector, or the start of the description (make, model and serial, or
-- the same with the connector after it in brackets).
local function names(output, display)
  output = tostring(output or "")
  if output:sub(1, 5) == "desc:" then
    local wanted = output:sub(6):match("^%s*(.-)%s*$")
    local short = display.description or ""
    local long = short .. " (" .. tostring(display.name) .. ")"
    return short:sub(1, #wanted) == wanted or long:sub(1, #wanted) == wanted
  end
  return output == display.name
end

local function has_rule(display)
  for _, spec in ipairs(made) do
    if names(spec.output, display) then return true end
  end
  return false
end

-- The display's preferred resolution at the highest refresh rate it has
-- there, as "WxH@R", or nil where the preferred mode is that already (a
-- rate under half a hertz more is the same rate: 60 and 59.94).
function displays.best_mode(display)
  local modes = display.available_modes or {}
  local preferred
  for _, mode in ipairs(modes) do
    if mode.preferred then
      preferred = mode
      break
    end
  end
  -- The kernel lists the preferred mode first.
  preferred = preferred or modes[1]
  if not preferred then return nil end
  local best = preferred
  for _, mode in ipairs(modes) do
    if mode.width == preferred.width and mode.height == preferred.height
      and (mode.refresh_rate or 0) > (best.refresh_rate or 0) + 0.5 then
      best = mode
    end
  end
  if best == preferred then return nil end
  local rate = string.format("%.2f", best.refresh_rate):gsub("0+$", ""):gsub("%.$", "")
  return string.format("%dx%d@%s", best.width, best.height, rate), best
end

local function gcd(a, b)
  while b ~= 0 do a, b = b, a % b end
  return a
end

-- A scale Hyprland takes for a <width>x<height> mode: one that divides it
-- into whole logical pixels, in steps of 1/120, the next one up from <scale>
-- (nova monitor and nova-hyprland-monitor-scaling round the same way).
local function clean(scale, width, height)
  local g = gcd(width * 120, height * 120)
  local k = math.min(math.floor(scale * 120 + 0.5), g)
  while k <= g do
    if g % k == 0 then return math.tointeger(k / 120) or k / 120 end
    k = k + 1
  end
  return scale
end

-- The scales Settings offers for a mode: 1, and the presets above it that
-- leave 720 logical lines or more.
local presets = { 1, 1.25, 1.5, 1.6, 2, 2.5, 3 }
function displays.scales(width, height)
  local out, seen = {}, {}
  for _, preset in ipairs(presets) do
    local scale = clean(preset, width, height)
    if (scale == 1 or math.min(width, height) / scale >= 720) and not seen[scale] then
      seen[scale] = true
      out[#out + 1] = scale
    end
  end
  table.sort(out)
  return out
end

-- The scale for a display plugged in, at a <width>x<height> mode.
function displays.scale_for(display, width, height)
  local scales = displays.scales(width, height)
  local mm_w, mm_h = tonumber(display.physical_width) or 0, tonumber(display.physical_height) or 0
  local inches = math.sqrt(mm_w ^ 2 + mm_h ^ 2) / 25.4
  -- A size the display says, of its own shape, and of a display seen from a
  -- desk: an EDID may give none (a projector), its shape only (16x9 mm), or
  -- a TV's, seen from across the room.
  local sized = mm_w > 0 and mm_h > 0 and math.abs((mm_w / mm_h) / (width / height) - 1) < 0.1
    and inches >= 10 and inches < 50
  if not sized then
    local lines = math.min(width, height)
    local pick = 1
    for _, scale in ipairs(scales) do
      if lines / scale >= 1080 then pick = scale end
    end
    return pick
  end
  local density = math.sqrt(width ^ 2 + height ^ 2) / inches
  local wanted = density / (inches < 18 and 136 or 110)
  local pick = 1
  for _, scale in ipairs(scales) do
    if math.abs(scale - wanted) < math.abs(pick - wanted) - 1e-9 then pick = scale end
  end
  return pick
end

-- The catch-all's rule made for <display> alone, with its preferred mode and
-- its scale worked out, or nil when there is nothing to work out.
function displays.rule_for(display, all)
  -- Hyprland's own stand-in when there is no display, and an output made
  -- by hand, have no modes of a display.
  if #(display.available_modes or {}) == 0 then return nil end
  local base = catch_all or { output = "", mode = "preferred", position = "auto", scale = "auto" }
  local rule = copy(base)
  local changed = false
  local width, height = tonumber(display.width) or 0, tonumber(display.height) or 0
  local w, h = tostring(base.mode or ""):match("^(%d+)x(%d+)")
  if w then width, height = tonumber(w), tonumber(h) end
  if base.mode == "preferred" then
    local mode, best = displays.best_mode(display)
    if mode then
      rule.mode, changed = mode, true
      width, height = best.width, best.height
    end
  end
  if base.scale == "auto" and not internal(display.name) and width > 0 and height > 0 then
    rule.scale, changed = displays.scale_for(display, width, height), true
  end
  if not changed then return nil end
  rule.output = displays.key(display, all)
  return rule
end

-- Every display Hyprland has with no rule of its own gets the catch-all's,
-- worked out; then the rules made for a display come after, to win as they
-- did. The end of the config runs this, and so does each display plugged in.
function displays.settle()
  if not real_monitor then return end
  local all = hl.get_monitors({ all = true }) or {}
  local any = false
  for _, display in ipairs(all) do
    if not has_rule(display) then
      local rule = displays.rule_for(display, all)
      if rule then
        real_monitor(rule)
        any = true
      end
    end
  end
  if any then
    for _, spec in ipairs(made) do real_monitor(spec) end
  end
end

-- Notes every rule made from here on (the config's, and those `hyprctl eval`
-- gives later), and settles each display as it is plugged in.
function displays.watch()
  if real_monitor then return end
  real_monitor = hl.monitor
  hl.monitor = function(spec, ...)
    record(spec)
    return real_monitor(spec, ...)
  end
  hl.on("monitor.added", function()
    local ok, problem = pcall(displays.settle)
    if not ok then io.stderr:write("nova displays: " .. tostring(problem) .. "\n") end
  end)
end

displays.watch()

return displays
