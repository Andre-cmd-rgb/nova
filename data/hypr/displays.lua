-- Displays plugged in and taken away, made to work as they do on a Mac
-- (docs/hardware.md#displays). Nova's defaults require this; the rules it
-- goes by are noted from the config's first line (monitor-rules.lua, which
-- bootstrap.lua requires), and toggles.lua, the last of the config, calls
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
--   * "auto" scale: one of the scales Settings offers, the nearest to the
--     display's pixel density over 110 to the inch, a desktop display's (136
--     for one under 18", seen from closer, as a laptop's panel, which gets
--     it too where its hardware profile does not name it). One that does not say its size (a projector, a size
--     that cannot be one) or a TV's (60 cm tall or more) is scaled by its
--     lines instead: to 1080 lines or more. Hyprland's own guess, 1, 1.5 or 2 by density, takes a display
--     with no size for a 2x one.
--
-- Each such display gets a rule of its own, the catch-all's with those two
-- worked out, matched by its make, model and serial ("desc:...") as Settings
-- matches it (by its connector where two have the same). Every rule made for
-- a display by name is made again after it, so that those still win. This
-- runs as the config loads, and again for each display plugged in: Hyprland
-- has then shown it at the catch-all's mode for a moment, and switches it.
-- The rule is remembered for the next time (display-modes.tsv, below), and
-- made as the config loads, so a display seen before lights at its best at
-- once, at the session's start too.

require("default.hypr.lib")

local displays = {}
nova.displays = displays

-- The rules made this load, from the config's first line on
-- (monitor-rules.lua, which bootstrap.lua requires first): those for one
-- display, in order, and the last catch-all. Hyprland's own, unwrapped
-- hl.monitor (rules.real) makes the rules worked out here, so they are not
-- among them.
local rules_made = require("default.hypr.monitor-rules")
local made = rules_made.made
local real_monitor = nil

local function copy(table_)
  local out = {}
  for key, value in pairs(table_) do out[key] = value end
  return out
end

-- Nova's catch-all, as ~/.config/hypr/monitors.lua has it: what a display
-- goes by where the config makes none.
local nova_catch_all = { output = "", mode = "preferred", position = "auto", scale = "auto" }

local function internal(name)
  name = tostring(name or "")
  return name:match("^eDP%-") ~= nil or name:match("^LVDS%-") ~= nil or name:match("^DSI%-") ~= nil
end

-- A display's match in a rule, as Settings (nova monitor) has it: its
-- description, which follows it from one port or dock to the next, unless
-- another display's starts with it (the same make and model, and the same
-- serial or none), as Hyprland's "desc:" would match that one too; its
-- connector for the laptop's panel.
function displays.key(display, all)
  local description = display.description or ""
  if internal(display.name) or description == "" then return display.name end
  for _, other in ipairs(all or {}) do
    if other.name ~= display.name and tostring(other.description or ""):sub(1, #description) == description then
      return display.name
    end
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
local function preferred_mode(display)
  local modes = display.available_modes or {}
  for _, mode in ipairs(modes) do
    if mode.preferred then return mode end
  end
  -- The kernel lists the preferred mode first.
  return modes[1]
end

function displays.best_mode(display)
  local modes = display.available_modes or {}
  local preferred = preferred_mode(display)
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
  -- a TV's, seen from across the room. A TV is told by its height, 60 cm or
  -- more (a 50" one), not its diagonal: a 57" 7680x2160 desk display is 39
  -- cm tall, a 49" ultrawide 34.
  local sized = mm_w > 0 and mm_h > 0 and math.abs((mm_w / mm_h) / (width / height) - 1) < 0.1
    and inches >= 10 and math.min(mm_w, mm_h) < 600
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
  local base = rules_made.catch_all or nova_catch_all
  local rule = copy(base)
  local changed = false
  local width, height = tonumber(display.width) or 0, tonumber(display.height) or 0
  local w, h = tostring(base.mode or ""):match("^(%d+)x(%d+)")
  if w then width, height = tonumber(w), tonumber(h) end
  if base.mode == "preferred" then
    -- At its preferred resolution, whatever mode it shows now (none, where
    -- it is off).
    local preferred = preferred_mode(display)
    width, height = preferred.width or width, preferred.height or height
    local mode = displays.best_mode(display)
    if mode then rule.mode, changed = mode, true end
  end
  if base.scale == "auto" and width > 0 and height > 0 then
    rule.scale, changed = displays.scale_for(display, width, height), true
  end
  if not changed then return nil end
  rule.output = displays.key(display, all)
  return rule
end

-- ----------------------------------------------------------- arrangement

-- Where the displays go, kept for the displays on as each was made
-- (Settings → Displays' arrangement, nova monitor), the latest first: maps
-- of a display's match (displays.key) to its "XxY". display-settings.lua
-- gives them, after its rules.
local arrangements = {}

local function is_position(value)
  return type(value) == "string" and value:match("^%-?%d+x%-?%d+$") ~= nil
end

-- <map> as an arrangement, or nil where it is anything else.
local function arrangement_of(map)
  if type(map) ~= "table" then return nil end
  local kept, any = {}, false
  for key, position in pairs(map) do
    if type(key) ~= "string" or key == "" or not is_position(position) then return nil end
    kept[key], any = position, true
  end
  return any and kept or nil
end

-- An arrangement display-settings.lua gives, after the ones before it.
function displays.arrangement(map)
  local kept = arrangement_of(map)
  if kept then arrangements[#arrangements + 1] = kept end
end

local function same_displays(one, other)
  for key in pairs(one) do
    if other[key] == nil then return false end
  end
  for key in pairs(other) do
    if one[key] == nil then return false end
  end
  return true
end

-- An arrangement just made in Settings (nova monitor, through hyprctl eval,
-- as it is tried and again as it is kept): in place of the one for the same
-- displays, and first, as display-arrangements.json now has it, so that the
-- displays go back to it, not to the one before, the next time they come
-- (a lid opened, a display plugged in again), without a reload of the config.
-- The displays settle with it, after the rules sent with it (changed).
function displays.arrangement_kept(map)
  local kept = arrangement_of(map)
  if not kept then return end
  for index = #arrangements, 1, -1 do
    if same_displays(arrangements[index], kept) then table.remove(arrangements, index) end
  end
  table.insert(arrangements, 1, kept)
  displays.changed()
end

-- The rule <display> goes by: the last made for it, else the one worked out
-- for it here (in <rules>), else the catch-all.
local function effective(display, rules)
  local found
  for _, spec in ipairs(made) do
    if names(spec.output, display) then found = spec end
  end
  if not found then
    for _, rule in ipairs(rules) do
      if names(rule.output, display) then found = rule end
    end
  end
  return found or rules_made.catch_all or nova_catch_all
end

-- ------------------------------------------------- sizes, as Hyprland has them

-- <x> as C's float holds it: Hyprland keeps a scale in one.
local function as_float(x)
  return (string.unpack("f", string.pack("f", x)))
end

local function whole(v)
  return v == math.floor(v)
end

-- C's round(), for sizes and steps, which are never below 0.
local function round(v)
  return math.floor(v + 0.5)
end

-- Hyprland's own scale for a display of <w>x<h> pixels, for "auto"
-- (CMonitor::getDefaultScale): by its pixels to the inch. One whose size in
-- millimetres is not known (a rule for a display not on) keeps the scale it
-- has, or 1.
local function default_scale(display, w, h)
  local mm_w, mm_h = tonumber(display.physical_width), tonumber(display.physical_height)
  if not mm_w or not mm_h then return tonumber(display.scale) or 1 end
  local ppi = math.sqrt(w ^ 2 + h ^ 2) / math.sqrt((mm_w / 25.4) ^ 2 + (mm_h / 25.4) ^ 2)
  if ppi > 200 then return 2 elseif ppi > 140 then return 1.5 end
  return 1
end

-- The scale Hyprland gives a display of <w>x<h> pixels for a rule's <scale>
-- (CMonitor::applyMonitorRule, Monitor.cpp): the number as the rule's text
-- has it, read as a float; or its own for "auto". One that does not divide
-- the mode into whole logical pixels is the nearest that does, in steps of
-- 1/120, the step it rounds to first, then one up, one down, two up...;
-- none within 89 steps, and it is its own (a whole one, for "auto").
function displays.real_scale(display, w, h, scale)
  local auto = scale == nil or scale == "" or tostring(scale):sub(1, 4) == "auto"
  local s
  if auto then
    s = default_scale(display, w, h)
  else
    s = tonumber(tostring(scale))
    if not s then return tonumber(display.scale) or 1 end
    s = s < 0.25 and 1 or as_float(s)
  end
  local function clean_at(step)
    return whole(w / step) and whole(h / step)
  end
  if clean_at(s) then return s end
  local search = round(s * 120)
  if clean_at(search / 120) then return as_float(search / 120) end
  for i = 1, 89 do
    if clean_at((search + i) / 120) then return as_float((search + i) / 120) end
    if clean_at((search - i) / 120) then return as_float((search - i) / 120) end
  end
  if auto then return as_float(round(search / 120)) end
  return as_float(default_scale(display, w, h))
end

-- A display's size by its rule, in logical pixels, as Hyprland makes it: the
-- rule's mode, or its preferred one for "preferred", else the mode it shows
-- now; at the scale Hyprland gives it for the rule's (real_scale), else the
-- one it has; turned by the rule's rotation, and rounded to whole pixels.
-- Sizes worked out any other way (the rule's scale as it is, unrounded) are
-- a few pixels off for a scale Hyprland moves to a step: a display put
-- against another by them covers it, or one taken to cover another does
-- not.
local function size_of(display, spec)
  local w, h = tostring(spec.mode or ""):match("^(%d+)x(%d+)")
  local preferred = spec.mode == "preferred" and preferred_mode(display)
  if not w and preferred then w, h = preferred.width, preferred.height end
  w, h = tonumber(w) or tonumber(display.width) or 0, tonumber(h) or tonumber(display.height) or 0
  if w <= 0 or h <= 0 then return 0, 0 end
  local scale = spec.scale
  if scale == nil then scale = display.scale end
  scale = displays.real_scale(display, w, h, scale)
  local transform = tonumber(spec.transform) or tonumber(display.transform) or 0
  if transform % 2 == 1 then w, h = h, w end
  return round(w / scale), round(h / scale)
end

-- Where a display on would be, by its rule, in logical pixels; nil where
-- Hyprland places it ("auto" and the like).
local function area(display, spec)
  local x, y = tostring(spec.position or ""):match("^(%-?%d+)x(%-?%d+)$")
  if not x then return nil end
  local w, h = size_of(display, spec)
  return { x = tonumber(x), y = tonumber(y), w = w, h = h }
end

local function overlap(a, b)
  return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
end

-- Where an arrangement puts the displays on (<on>), at the sizes they have
-- now, by their match. Settings puts each display edge to edge with another
-- (nova monitor position); one made larger or smaller since (another scale,
-- mode or rotation, from Settings or the bar) would then cover the one next
-- to it, which Hyprland calls an invalid layout, or leave a gap the pointer
-- cannot cross. So, from the left, each display goes against the one it was
-- beside, as far up or down from it as it was; one beside none, under the
-- one it was under; one under none, where it was.
--
-- Settings puts a display beside another with their tops in line, and under
-- or over one with their left edges in line, so that is the one it was put
-- against: a display beside one and under another (B right of A, C under B,
-- and A as tall as C reaches) goes under the one its edge is in line with.
-- Only where no edge is in line does it go by which it overlaps, at the
-- sizes they have now.
local function fitted(on, arrangement)
  local items = {}
  for _, entry in ipairs(on) do
    local x, y = arrangement[entry.key]:match("^(%-?%d+)x(%-?%d+)$")
    local size = area(entry.display, { position = "0x0", mode = entry.spec.mode, scale = entry.spec.scale,
      transform = entry.spec.transform })
    items[#items + 1] = { key = entry.key, ax = tonumber(x), ay = tonumber(y), w = size.w, h = size.h }
  end
  table.sort(items, function(a, b)
    if a.ax ~= b.ax then return a.ax < b.ax end
    return a.ay < b.ay
  end)
  local placed, at = {}, {}
  for _, item in ipairs(items) do
    -- The one it is beside or under with an edge in line, and the one it
    -- overlaps beside or under; the rightmost, the lowest, of each.
    local beside, under, beside_overlap, under_overlap
    local function right(a, b) return not a or b.x + b.w > a.x + a.w end
    local function lower(a, b) return not a or b.y + b.h > a.y + a.h end
    for _, other in ipairs(placed) do
      if other.ax < item.ax and other.ay == item.ay then
        if right(beside, other) then beside = other end
      elseif other.ay < item.ay and other.ax == item.ax then
        if lower(under, other) then under = other end
      elseif other.ax < item.ax and item.ay < other.ay + other.h and other.ay < item.ay + item.h then
        if right(beside_overlap, other) then beside_overlap = other end
      elseif other.ay < item.ay and item.ax < other.ax + other.w and other.ax < item.ax + item.w then
        if lower(under_overlap, other) then under_overlap = other end
      end
    end
    if not beside and not under then beside, under = beside_overlap, under_overlap end
    local x, y = item.ax, item.ay
    if beside then
      x, y = beside.x + beside.w, beside.y + (item.ay - beside.ay)
    elseif under then
      x, y = under.x + (item.ax - under.ax), under.y + under.h
    end
    item.x, item.y = math.floor(x + 0.5), math.floor(y + 0.5)
    placed[#placed + 1] = item
    at[item.key] = string.format("%dx%d", item.x, item.y)
  end
  return at
end

-- The rules that put the displays on where they go: as their arrangement has
-- them, where one was kept for these same displays, fitted to their sizes
-- now; otherwise as their rules have them. Either way, a display that would
-- then cover another goes where Hyprland puts it, beside them ("auto"); the
-- laptop's panel stays.
-- <spec> for <entry>'s display at <position>, by its match.
local function moved(entry, spec, position)
  spec = copy(spec)
  spec.position = position
  if spec.output == nil or spec.output == "" then spec.output = entry.key end
  return spec
end

-- The displays on, each with the rule it goes by (its own, one in <rules>,
-- or the catch-all), in Hyprland's order. Not one off or showing another's
-- picture (mirror).
local function on_entries(all, rules)
  local on = {}
  for _, display in ipairs(all) do
    if display.enabled ~= false and #(display.available_modes or {}) > 0 then
      local spec = effective(display, rules)
      if spec.disabled ~= true and (spec.mirror == nil or spec.mirror == "") then
        on[#on + 1] = { display = display, key = displays.key(display, all), rule = spec, spec = spec, order = #on }
      end
    end
  end
  return on
end

-- Each display on where the arrangement kept for those same displays has
-- it, fitted to the sizes they have now; where none is kept, where its
-- rule has it.
local function arrange(on)
  for _, arrangement in ipairs(on[2] and arrangements or {}) do
    local count = 0
    for _ in pairs(arrangement) do count = count + 1 end
    local fits = count == #on
    for _, entry in ipairs(on) do fits = fits and arrangement[entry.key] ~= nil end
    if fits then
      local at = fitted(on, arrangement)
      for _, entry in ipairs(on) do
        if at[entry.key] ~= entry.spec.position then entry.spec = moved(entry, entry.spec, at[entry.key]) end
      end
      return
    end
  end
end

-- The last word on where the displays on go: none covers another. Hyprland
-- calls such a layout invalid, and Settings would draw one display over
-- the other. Of two that would, the first stays: the laptop's panel first,
-- then by their match (displays.key), not in Hyprland's order, which is the
-- order they came in, so that it is the same one each time those displays
-- are on; by Hyprland's, one plugged in again swapped sides with the other.
-- The other goes where Hyprland puts a display with no place of its own
-- ("auto"): right of all the others, which covers none. Each such move is
-- said in the journal (Hyprland's stderr), once: not again at each settle
-- after, while the rules that ask for it stay.
local said = {}
local function unclash(on)
  table.sort(on, function(a, b)
    if internal(a.display.name) ~= internal(b.display.name) then return internal(a.display.name) end
    if a.key ~= b.key then return a.key < b.key end
    return a.order < b.order
  end)
  local taken, saying = {}, {}
  for _, entry in ipairs(on) do
    local here = area(entry.display, entry.spec)
    local covered
    for _, other in ipairs(here and taken or {}) do
      if not covered and overlap(here, other.box) then covered = other end
    end
    if covered then
      local line = string.format("nova displays: %s at %s would cover %s; put beside the others\n", entry.key,
        tostring(entry.spec.position), covered.key)
      if not said[line] then io.stderr:write(line) end
      saying[line] = true
      entry.spec = moved(entry, entry.spec, "auto")
    elseif here then
      taken[#taken + 1] = { box = here, key = entry.key }
    end
  end
  said = saying
end

-- The displays on as Hyprland lays them out by their rules: each with a
-- place of its own there, then each of the rest right of all before it, at
-- the top. Gives each entry its box.
local function laid_out(on)
  local right = 0
  for _, entry in ipairs(on) do
    entry.box = area(entry.display, entry.spec)
    if entry.box then right = math.max(right, entry.box.x + entry.box.w) end
  end
  for _, entry in ipairs(on) do
    if not entry.box then
      local w, h = size_of(entry.display, entry.spec)
      entry.box = { x = right, y = 0, w = w, h = h }
      right = right + w
    end
  end
  return on
end

-- The rules that put the displays on (<all>, with the rules worked out in
-- <rules>) where their arrangement has them, none covering another: those
-- whose place differs from the rule they go by.
function displays.place(all, rules)
  local on = on_entries(all, rules)
  arrange(on)
  unclash(on)
  local out = {}
  for _, entry in ipairs(on) do
    if entry.spec.position ~= entry.rule.position then out[#out + 1] = entry.spec end
  end
  return out
end

-- Each display seen in this Lua state, as a plain table of what sizes it:
-- its connector and description, its modes, its size in millimetres, and
-- the mode, scale and rotation it had; the latest first, one for each
-- connector and description. Hyprland's own object for a display says
-- nothing once the display is gone.
local seen_displays = {}
local seen_kept = 32

local function note_seen(all)
  for index = #all, 1, -1 do
    local display = all[index]
    local modes = {}
    for i, mode in ipairs(display.available_modes or {}) do
      modes[i] = { width = mode.width, height = mode.height, refresh_rate = mode.refresh_rate, preferred = mode.preferred }
    end
    if #modes > 0 then
      local entry = { name = display.name, description = display.description, available_modes = modes,
        physical_width = display.physical_width, physical_height = display.physical_height,
        width = display.width, height = display.height, scale = display.scale, transform = display.transform }
      -- One that is off may have no mode now: its preferred one.
      if (tonumber(entry.width) or 0) <= 0 or (tonumber(entry.height) or 0) <= 0 then
        local preferred = preferred_mode(entry)
        entry.width, entry.height = preferred.width, preferred.height
      end
      for i = #seen_displays, 1, -1 do
        local other = seen_displays[i]
        if other.name == entry.name and other.description == entry.description then table.remove(seen_displays, i) end
      end
      table.insert(seen_displays, 1, entry)
    end
  end
  while #seen_displays > seen_kept do table.remove(seen_displays) end
end

-- The display a rule held for <output> is for, to size it by: as Hyprland
-- lists it, off, or as it was when last seen, taken away since; a point
-- for one never seen in this Lua state.
local function stand_in(output)
  for _, display in ipairs(seen_displays) do
    if names(output, display) then return display end
  end
  local point = output:sub(1, 5) == "desc:" and { name = "", description = output:sub(6) }
    or { name = output, description = "" }
  point.width, point.height, point.scale = 1, 1, 1
  return point
end

-- Hyprland puts a display plugged in (or switched on) where the rule it
-- holds for it says, and only then tells the config, which settles it: a
-- rule left from before (the place it had beside displays since moved,
-- Settings' place for it when it was alone, one of yours) would show it
-- over another until then. So each rule Hyprland holds for a display not
-- on, with a place that would cover one of the displays on as they are
-- now, is made "auto" ahead of it; it comes right of the others, and settle
-- puts it where it goes. The display is sized as Hyprland would size it by
-- that rule (a "preferred" mode is its own, an "auto" scale by its size):
-- as Hyprland lists it, off, or as it was when it was last seen here. Only
-- one never seen since the config loaded, whose size nothing can know
-- before it comes, is taken as a point at its place, unless the rule names
-- its mode. <after>: the rules about to be sent, by output, as Hyprland will
-- hold them.
local function ahead(all, on, after)
  local out, outputs = {}, {}
  for output in pairs(rules_made.held) do outputs[#outputs + 1] = output end
  for output in pairs(after) do
    if not rules_made.held[output] then outputs[#outputs + 1] = output end
  end
  table.sort(outputs)
  laid_out(on)
  for _, output in ipairs(outputs) do
    local spec = after[output] or rules_made.held[output]
    local named = output == ""
    for _, display in ipairs(all) do named = named or (display.enabled ~= false and names(output, display)) end
    local x, y = tostring(spec.position or ""):match("^(%-?%d+)x(%-?%d+)$")
    if x and not named and spec.disabled ~= true and (spec.mirror == nil or spec.mirror == "") then
      local box = area(stand_in(output), spec)
      for _, entry in ipairs(on) do
        if box and overlap(box, entry.box) then
          out[#out + 1] = moved({ key = output }, spec, "auto")
          box = nil
        end
      end
    end
  end
  return out
end

-- ------------------------------------------------------- remembered modes

-- The rule worked out for each display, kept from one session to the next
-- in $XDG_STATE_HOME/nova/display-modes.tsv by its match, with the catch-all
-- it was worked out from, the latest first. At the end of the config, the
-- one for each display not on yet is made before the display comes, so it
-- lights at its best refresh and scale at once: at the session's start, when
-- no display is on yet as the config loads, and when one Nova has seen
-- before is plugged in, which would otherwise light at the catch-all's mode
-- and switch a moment later. A display never seen before still does that,
-- once. Kept for displays known by make, model and serial, and the laptop's
-- panel; written only when a display's worked-out rule changes.
--
-- The file is data, read as text and never run: a line for each display,
-- its fields apart by tabs: the match, the catch-all it was worked out from,
-- then the rule's settings as key=value. Only the keys a rule worked out
-- from a catch-all holds are written or taken, each in the shape Hyprland
-- takes it in; a line with anything else is left out whole. Never disabled
-- or mirror, which would leave a display dark or showing another's picture,
-- nor a file's path (icc).

displays.modes_file = nova.state .. "/display-modes.tsv"
local modes_kept = 32
local remembered = {} -- { output, from, rule }, the latest first
local remembered_made = false

-- A rule but its output, as one line: whether a rule was worked out from
-- this catch-all, or is the same rule as another.
local function signature(spec)
  local keys = {}
  for key in pairs(spec) do
    if key ~= "output" then keys[#keys + 1] = key end
  end
  table.sort(keys)
  local parts = {}
  for _, key in ipairs(keys) do parts[#parts + 1] = key .. "=" .. tostring(spec[key]) end
  return table.concat(parts, ",")
end

-- A number from <low> to <high>, a whole one if <whole>, read from text.
local function number_in(low, high, whole)
  return function(text)
    local value = tonumber(text)
    if value and value >= low and value <= high and (not whole or math.type(value) == "integer") then return value end
  end
end
local function word(text)
  if text:match("^[%w_]+$") then return text end
end
local mode_words = { preferred = true, highrr = true, highres = true, maxwidth = true }

-- Each key a remembered rule may hold: its value from the text written for
-- it, or nothing for one Hyprland would not take.
local shapes = {
  mode = function(text)
    if mode_words[text] or text:match("^%d+x%d+$") or text:match("^%d+x%d+@%d+%.?%d*$") then return text end
  end,
  position = function(text)
    if text:match("^auto[%a-]*$") or text:match("^%-?%d+x%-?%d+$") then return text end
  end,
  scale = function(text)
    if text == "auto" then return text end
    return number_in(0.1, 10)(text)
  end,
  transform = number_in(0, 7, true),
  bitdepth = number_in(8, 10, true),
  vrr = number_in(-1, 3, true),
  cm = word,
  sdr_eotf = word,
  sdrbrightness = number_in(0, 10),
  sdrsaturation = number_in(0, 10),
  sdr_min_luminance = number_in(0, 100000),
  sdr_max_luminance = number_in(0, 100000, true),
  min_luminance = number_in(-1, 100000),
  max_luminance = number_in(-1, 100000, true),
  max_avg_luminance = number_in(-1, 100000, true),
  supports_wide_color = number_in(-1, 1, true),
  supports_hdr = number_in(-1, 1, true),
}

-- A value as the file has it: a float as precisely as it is.
local function text_of(value)
  if math.type(value) == "float" then return string.format("%.17g", value) end
  if type(value) == "string" or type(value) == "number" then return tostring(value) end
end

-- Whether a field can go in a line: no tab or line break in it.
local function field(text)
  return type(text) == "string" and not text:find("[\t\r\n]")
end

-- A display's match the file may hold: by make, model and serial, or the
-- laptop's panel.
local function rememberable(output)
  return field(output) and ((output:sub(1, 5) == "desc:" and #output > 5) or internal(output))
end

-- What earlier sessions worked out: the first 64 KiB of the file, a line at
-- a time, and only a line of the shape written here.
local function load_modes()
  local file = io.open(displays.modes_file, "r")
  if not file then return end
  local text = file:read(65536) or ""
  file:close()
  local seen = {}
  for line in text:gmatch("[^\n]+") do
    if #remembered >= modes_kept then break end
    local fields = {}
    for each in (line .. "\t"):gmatch("([^\t]*)\t") do fields[#fields + 1] = each end
    local output, from = fields[1], fields[2]
    local rule = rememberable(output) and not seen[output] and from and from ~= "" and #fields > 2 and { output = output }
    for index = 3, #fields do
      if not rule then break end
      local key, value = fields[index]:match("^([%a_]+)=(.*)$")
      value = key and shapes[key] and rule[key] == nil and shapes[key](value)
      if value then rule[key] = value else rule = nil end
    end
    if rule then
      seen[output] = true
      remembered[#remembered + 1] = { output = output, from = from, rule = rule }
    end
  end
end

local function save_modes()
  local lines = { "# Written by Nova (data/hypr/displays.lua): the rule worked out for each display." }
  for _, entry in ipairs(remembered) do
    local keys = {}
    for key in pairs(entry.rule) do
      if key ~= "output" then keys[#keys + 1] = key end
    end
    table.sort(keys)
    local fields = { entry.output, entry.from }
    for _, key in ipairs(keys) do fields[#fields + 1] = key .. "=" .. text_of(entry.rule[key]) end
    lines[#lines + 1] = table.concat(fields, "\t")
  end
  local path = displays.modes_file
  local new = path .. ".new"
  local file = io.open(new, "w")
  if not file then
    os.execute("mkdir -p " .. nova.quote(path:match("^(.*)/[^/]*$")))
    file = io.open(new, "w")
  end
  if not file then return end
  file:write(table.concat(lines, "\n"), "\n")
  file:close()
  os.rename(new, path)
end

-- <rule>, worked out for <display>, kept for the next time it comes.
local function remember(rule, display)
  if not rememberable(rule.output) or (rule.output:sub(1, 5) ~= "desc:" and rule.output ~= display.name) then return end
  -- Only what the file takes back as it is (a catch-all of yours may hold
  -- more).
  for key, value in pairs(rule) do
    local text = text_of(value)
    if key ~= "output" and not (shapes[key] and text and shapes[key](text) == value) then return end
  end
  local from = signature(rules_made.catch_all or nova_catch_all)
  if not field(from) then return end
  for index, entry in ipairs(remembered) do
    if entry.output == rule.output then
      if entry.from == from and signature(entry.rule) == signature(rule) then return end
      table.remove(remembered, index)
      break
    end
  end
  table.insert(remembered, 1, { output = rule.output, from = from, rule = copy(rule) })
  while #remembered > modes_kept do table.remove(remembered) end
  save_modes()
end

-- The rules remembered for displays not on, worked out from the catch-all
-- the config has now, for displays no rule of the config names.
local function remembered_rules(all)
  local out = {}
  local from = signature(rules_made.catch_all or nova_catch_all)
  for _, entry in ipairs(remembered) do
    local named = false
    for _, display in ipairs(all) do named = named or names(entry.output, display) end
    -- As the display would be, for the config's rules to name it.
    local display = entry.output:sub(1, 5) == "desc:" and { name = "", description = entry.output:sub(6) }
      or { name = entry.output, description = "" }
    if entry.from == from and not named and not has_rule(display) then out[#out + 1] = copy(entry.rule) end
  end
  return out
end

load_modes()

-- -------------------------------------------------------------- settle

-- Tells whoever shows the displays (Settings, which reads them again) that
-- Nova moved or rescaled them: custom>>nova-displays on Hyprland's event
-- socket. Hyprland 0.57.2 tells of a display that comes or goes, and of
-- nothing moved or rescaled.
local function tell()
  if type(hl.dispatch) == "function" and type(hl.dsp) == "table" and type(hl.dsp.event) == "function" then
    pcall(function() hl.dispatch(hl.dsp.event("nova-displays")) end)
  end
end

-- Whether rule <b> is rule <a>: the same keys, the same values.
local function same_rule(a, b)
  if a == nil or b == nil then return a == b end
  for key, value in pairs(a) do
    if b[key] ~= value then return false end
  end
  for key in pairs(b) do
    if a[key] == nil then return false end
  end
  return true
end

-- Every display Hyprland has with no rule of its own gets the catch-all's,
-- worked out; then the rules made for a display come after, to win as they
-- did; then the displays on are put where their arrangement has them, and,
-- last, none covering another (unclash); and a rule held for a display not
-- on that would show it over one of them is made "auto" ahead of it. The
-- end of the config runs this, and so does each display plugged in, taken
-- away, switched on or off, a scale from the keys, and each change from
-- Settings. The first time, at the end of the config, the rules remembered
-- for displays not on yet go first. Nothing is sent where Hyprland holds
-- each of those rules already (rules_made.held), and all of it where it
-- does not: Hyprland applies them together, at its next frame, so no step
-- between shows one display over another. Whether it sent any, which it
-- tells Settings of (tell).
function displays.settle()
  if not real_monitor then return end
  local all = hl.get_monitors({ all = true }) or {}
  note_seen(all)
  local rules = {}
  if not remembered_made then
    remembered_made = true
    rules = remembered_rules(all)
  end
  local worked_out = {}
  for _, display in ipairs(all) do
    if not has_rule(display) then
      local rule = displays.rule_for(display, all)
      if rule then
        rules[#rules + 1] = rule
        worked_out[#worked_out + 1] = rule
        remember(rule, display)
      end
    end
  end
  local on = on_entries(all, worked_out)
  arrange(on)
  unclash(on)
  local placed = {}
  for _, entry in ipairs(on) do
    if entry.spec.position ~= entry.rule.position then placed[#placed + 1] = entry.spec end
  end
  local sequence = {}
  -- What Hyprland would hold after them, against what it holds.
  local after = {}
  local function add(list)
    for _, spec in ipairs(list) do
      sequence[#sequence + 1] = spec
      local rule = copy(after[spec.output] or rules_made.held[spec.output] or {})
      for key, value in pairs(spec) do rule[key] = value end
      after[spec.output] = rule
    end
  end
  add(rules)
  add(made)
  add(placed)
  add(ahead(all, on, after))
  local differs = false
  for output, rule in pairs(after) do differs = differs or not same_rule(rule, rules_made.held[output]) end
  if not differs then return false end
  for _, spec in ipairs(sequence) do real_monitor(spec) end
  tell()
  return true
end

-- ---------------------------------------------------------------- switch

-- The rule each display had, by its match, before the bar switched it off.
local before_off = {}

-- A display switched off or on by the bar's Display menu, and on by nova
-- monitor for one Settings keeps nothing for, through hyprctl eval. Off is a
-- rule for the display itself, by its make, model and serial as Settings
-- matches it, so a display plugged into its port later is not off too. On
-- is the rule it had before (Settings', a profile's, yours), or else the one
-- worked out for it: its best refresh and its scale, not Hyprland's
-- "preferred" and its own guess at a scale.
function displays.switch(name, on)
  local all = hl.get_monitors({ all = true }) or {}
  local display
  for _, each in ipairs(all) do
    if each.name == name then display = each end
  end
  if not display then return end
  local key = displays.key(display, all)
  if not on then
    for _, spec in ipairs(made) do
      if spec.output == key and spec.disabled ~= true then before_off[key] = copy(spec) end
    end
    hl.monitor({ output = key, disabled = true })
    return
  end
  local rule = before_off[key]
  before_off[key] = nil
  if not rule then
    for _, spec in ipairs(made) do
      if names(spec.output, display) and spec.disabled ~= true then rule = copy(spec) end
    end
  end
  rule = rule or displays.rule_for(display, all) or copy(rules_made.catch_all or nova_catch_all)
  -- Said, as Hyprland keeps the off rule's disabled where a rule for the
  -- same output leaves it out.
  rule.output, rule.disabled = key, false
  hl.monitor(rule)
  -- In the same go, where it comes: where the arrangement kept for the
  -- displays on with it has them all, or beside the others where its rule
  -- would show it over one. Hyprland applies the rules together, so it
  -- never lights over another; settle runs again once it is on.
  if not real_monitor then return end
  local shown = {}
  for _, each in ipairs(all) do
    shown[#shown + 1] = each ~= display and each
      or setmetatable({ enabled = true }, { __index = function(_, field) return display[field] end })
  end
  for _, spec in ipairs(displays.place(shown, {})) do real_monitor(spec) end
end

-- A display's scale from the scale keys or the bar's Display menu
-- (nova-hyprland-monitor-scaling), through hyprctl eval, for that display
-- alone: the rule it goes by now (Settings', a profile's, yours, or the one
-- worked out for it) at the new scale, by its make, model and serial, and
-- where it was, not "auto". The displays are settled after it, so an
-- arrangement is fitted to the new size and nothing else moves. nova monitor
-- keeps the scale in Settings for the next load.
function displays.set_scale(name, scale)
  scale = tonumber(scale)
  if not scale or scale <= 0 then return end
  local all = hl.get_monitors({ all = true }) or {}
  local display
  for _, each in ipairs(all) do
    if each.name == name then display = each end
  end
  if not display then return end
  local rule
  for _, spec in ipairs(made) do
    if names(spec.output, display) and spec.disabled ~= true then rule = copy(spec) end
  end
  rule = rule or displays.rule_for(display, all) or copy(rules_made.catch_all or nova_catch_all)
  rule.output, rule.scale, rule.disabled = displays.key(display, all), scale, false
  hl.monitor(rule)
  -- In the same go, where its arrangement has it at the new size, the
  -- others against it, none over another; Settings told of it once.
  displays.changed()
end

-- A display's rule changed from outside: the lid's clamshell, a wake, or
-- Settings, through hyprctl eval, after the rule. The displays settle in
-- the same go, and Settings is told even where none moves (a scale alone),
-- once.
function displays.changed()
  if not displays.settle() then tell() end
end

-- The laptop's panel off for another display, or back on, from the
-- clamshell pass (nova-hyprland-monitor-clamshell) and from SUPER+CTRL+Delete
-- (nova-hyprland-monitor-internal), each through one hyprctl eval, in place
-- of a reload of the whole config: off is the rule the clamshell's or the
-- key's file makes at the next load. Hyprland makes a rule for the same output
-- over the old one, so back on, disabled = false gives back the keys the
-- panel's rule had (its profile's, monitors.lua's, Settings'). A rule that
-- was the clamshell's alone, made at a load while the panel was off, is
-- forgotten here, so the panel's rule is worked out again, as at a load
-- without it. The displays settle in the same go. (A rule of yours that
-- names the panel by its make and model, "desc:", is not made again after
-- it: until the next load, the panel goes by its rule by connector, where
-- a load would have that "desc:" rule win.)
function displays.panel(name, on)
  hl.monitor({ output = name, disabled = not on })
  if on then
    for index = #made, 1, -1 do
      local spec = made[index]
      if spec.output == name then
        local own = false
        for key in pairs(spec) do own = own or (key ~= "output" and key ~= "disabled") end
        if not own then table.remove(made, index) end
      end
    end
  end
  displays.changed()
end

-- ------------------------------------------------------------- workspaces

-- A display's workspaces go back to it when it comes back, the one it showed
-- in view again, as on a Mac. Nova's Hyprland does that itself, by the
-- display's make, model and serial, on any connector, and keeps them from
-- another display that comes on the connector first (a projector on the desk
-- monitor's cable): packaging/hyprland's
-- workspace-return-by-description.patch. Arch's Hyprland, which a release has
-- while Nova's patches are not on Arch's version or recipe yet, goes by the
-- connector alone: one that comes back on another (the laptop's other USB-C
-- port, or a dock, whose MST names its connectors anew at each plug) is a new
-- display to it, and another display on the connector it left gets its
-- workspaces, in C++, before any handler here runs, which to Nova is a move
-- like one by hand. So the workspaces that had to leave a display are
-- remembered here too, by the display's key (its make, model and serial), and
-- moved back as it comes, on any connector. A workspace moved by hand in
-- between lives where it was moved to.
--
-- What is remembered outlives a reload of the config (a new Lua state) in
-- $XDG_RUNTIME_DIR/nova/display-workspaces.lua, for this Hyprland alone (its
-- instance signature), written as a display goes and as it comes back,
-- never at a switch of workspace.

local where = {}  -- workspace -> the key of the display it is on
local shown = {}  -- display key -> the workspace it shows
local homes = {}  -- workspace -> the key of the display it had to leave
local showed = {} -- key of a display that went -> the workspace it showed

local function setting(name)
  local value = os.getenv(name)
  if value == nil or value == "" then return nil end
  return value
end

local runtime = setting("XDG_RUNTIME_DIR")
displays.state_file = runtime and runtime .. "/nova/display-workspaces.lua"
local instance = setting("HYPRLAND_INSTANCE_SIGNATURE") or ""

-- The workspace as hl.dsp takes it: its number, or name:<name>.
local function workspace_id(workspace)
  local id = tonumber(workspace.id)
  if id and id > 0 then return tostring(math.tointeger(id) or id) end
  return "name:" .. tostring(workspace.name)
end

local function all_displays()
  return hl.get_monitors({ all = true }) or {}
end

-- Whether a display of <key> is on.
local function present(key, all)
  for _, display in ipairs(all) do
    if display.enabled ~= false and displays.key(display, all) == key then return true end
  end
  return false
end

local function save()
  local path = displays.state_file
  if not path then return end
  local lines = { "return {", string.format("  instance = %q,", instance), "  homes = {" }
  for workspace, key in pairs(homes) do lines[#lines + 1] = string.format("    [%q] = %q,", workspace, key) end
  lines[#lines + 1] = "  },"
  lines[#lines + 1] = "  showed = {"
  for key, workspace in pairs(showed) do lines[#lines + 1] = string.format("    [%q] = %q,", key, workspace) end
  lines[#lines + 1] = "  },"
  lines[#lines + 1] = "}"
  local new = path .. ".new"
  local file = io.open(new, "w")
  if not file then
    os.execute("mkdir -p " .. nova.quote(path:match("^(.*)/[^/]*$")))
    file = io.open(new, "w")
  end
  if not file then return end
  file:write(table.concat(lines, "\n"), "\n")
  file:close()
  os.rename(new, path)
end

-- What this Hyprland remembered before the config was loaded again. Read
-- with no globals: only the table's strings are taken.
local function load_state()
  local path = displays.state_file
  if not path then return end
  local chunk = loadfile(path, "t", {})
  local ok, found = false, nil
  if chunk then ok, found = pcall(chunk) end
  if not ok or type(found) ~= "table" or found.instance ~= instance then return end
  for workspace, key in pairs(type(found.homes) == "table" and found.homes or {}) do
    if type(workspace) == "string" and type(key) == "string" then homes[workspace] = key end
  end
  for key, workspace in pairs(type(found.showed) == "table" and found.showed or {}) do
    if type(key) == "string" and type(workspace) == "string" then showed[key] = workspace end
  end
end

-- Where each workspace is, and what each display shows, as Hyprland has them.
local function look()
  local all = all_displays()
  for _, display in ipairs(all) do
    local active = display.enabled ~= false and display.active_workspace
    if active then shown[displays.key(display, all)] = workspace_id(active) end
  end
  for _, workspace in ipairs(hl.get_workspaces() or {}) do
    if not workspace.special and workspace.monitor then
      where[workspace_id(workspace)] = displays.key(workspace.monitor, all)
    end
  end
end

-- A workspace moved to <display>: by Hyprland, as the display it was on
-- went, or by hand.
function displays.workspace_moved(workspace, display)
  if workspace.special then return end
  local all = all_displays()
  local id, to = workspace_id(workspace), displays.key(display, all)
  local from = where[id]
  where[id] = to
  if from and from ~= to and not present(from, all) then
    -- Two displays going at once (a dock's) move one's workspaces through
    -- the other: the first display left is the one to go back to.
    homes[id] = homes[id] or from
    showed[from] = showed[from] or shown[from]
    save()
  elseif homes[id] then
    -- Back on its display (Hyprland's doing: Nova's on any connector, Arch's
    -- on the one it left), or moved by hand: either way it lives here now.
    homes[id] = nil
    save()
  end
end

function displays.workspace_created(workspace)
  if workspace.special or not workspace.monitor then return end
  where[workspace_id(workspace)] = displays.key(workspace.monitor, all_displays())
end

-- An empty workspace left behind goes: nothing is left to move back, and a
-- workspace of that number made later is another one. Hyprland tells it as
-- the workspace is destroyed, when what it hands over has nothing left to
-- read, so the workspaces still there are what counts.
function displays.workspace_removed()
  local alive = {}
  for _, workspace in ipairs(hl.get_workspaces() or {}) do alive[workspace_id(workspace)] = true end
  local changed = false
  for id in pairs(where) do
    if not alive[id] then where[id] = nil end
  end
  for id in pairs(homes) do
    if not alive[id] then
      homes[id] = nil
      changed = true
    end
  end
  for key, id in pairs(showed) do
    if not alive[id] then
      showed[key] = nil
      changed = true
    end
  end
  if changed then save() end
end

function displays.workspace_shown(workspace)
  local display = workspace.monitor
  if workspace.special or not display or display.enabled == false then return end
  shown[displays.key(display, all_displays())] = workspace_id(workspace)
end

-- A display plugged in: the workspaces that had to leave it go back, and
-- the one it showed is shown again (where Hyprland has not shown it: it
-- does, back on the connector the display left).
function displays.bring_back(display)
  local all = all_displays()
  local key = displays.key(display, all)
  local changed = false
  for _, workspace in ipairs(hl.get_workspaces() or {}) do
    local id = workspace_id(workspace)
    if homes[id] == key then
      homes[id] = nil
      changed = true
      if not (workspace.monitor and workspace.monitor.name == display.name) then
        hl.dispatch(hl.dsp.workspace.move({ workspace = id, monitor = display.name }))
      end
    end
  end
  local was = showed[key]
  if was then
    showed[key] = nil
    changed = true
    for _, workspace in ipairs(hl.get_workspaces() or {}) do
      local active = display.active_workspace
      if workspace_id(workspace) == was and workspace.monitor and workspace.monitor.name == display.name
          and not (active and workspace_id(active) == was) then
        display:set_workspace(was)
      end
    end
  end
  if changed then save() end
end

-- ------------------------------------------------------------------ watch

local function guarded(fn)
  return function(...)
    local ok, problem = pcall(fn, ...)
    if not ok then io.stderr:write("nova displays: " .. tostring(problem) .. "\n") end
  end
end

-- Settles each display as it is plugged in, and follows the workspaces.
-- Where there is no Hyprland to make rules (monitor-rules.lua found no
-- hl.monitor), nothing.
function displays.watch()
  if real_monitor or not rules_made.real then return end
  real_monitor = rules_made.send
  load_state()
  guarded(look)()
  hl.on("monitor.added", guarded(function(display)
    displays.settle()
    displays.bring_back(display)
  end))
  hl.on("monitor.removed", guarded(displays.settle))
  hl.on("workspace.move_to_monitor", guarded(displays.workspace_moved))
  hl.on("workspace.created", guarded(displays.workspace_created))
  hl.on("workspace.removed", guarded(displays.workspace_removed))
  hl.on("workspace.active", guarded(displays.workspace_shown))
end

displays.watch()

return displays
