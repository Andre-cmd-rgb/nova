-- Displays plugged in and taken away: each comes up at its best, stands where
-- it was put, and has its workspaces back.
--
-- A display no rule names (in ~/.config/nova/hypr/monitors.lua or Settings →
-- Displays) goes by the catch-all: mode = "preferred", position = "auto",
-- scale = "auto". Two of those are worked out here rather than by Hyprland:
-- its "preferred" is 60 Hz on most faster displays, and its "auto" scale is
-- wrong for a display that does not say its size. Such a display gets a rule
-- of its own, the catch-all's with both worked out.
--
-- This runs as the config loads (toggles.lua calls settle() last), for each
-- display that comes or goes, and after each change from Settings and the
-- keys, which call it through hyprctl eval.

require("default.hypr.lib")

local displays = {}
nova.displays = displays

local function copy(from)
  local out = {}
  for key, value in pairs(from) do out[key] = value end
  return out
end

-- ------------------------------------------------------------------ rules

-- The rules the config and Settings make for one display, in Hyprland's order
-- (made again for the same output, a rule goes last), and the catch-all.
local made, catch_all = {}, { output = "", mode = "preferred", position = "auto", scale = "auto" }
-- Every rule as Hyprland holds it, by its output: Nova's worked-out ones too.
local held = {}

-- Hyprland keeps what a later rule for the same output leaves out.
local function over(rule, spec)
  rule = copy(rule or {})
  for key, value in pairs(spec) do rule[key] = value end
  return rule
end

local hyprland_monitor = hl.monitor

-- A rule of Nova's own, which is not noted as made.
local function send(spec)
  hyprland_monitor(spec)
  held[spec.output] = over(held[spec.output], spec)
end

hl.monitor = function(spec)
  -- Hyprland applies a rule again when it differs from the one in force, but
  -- does not look at its variable refresh: changed alone, that would wait for
  -- the display to be plugged in again. So each goes with a saturation of its
  -- own, which at 0 and below is none to Hyprland. One of yours stays.
  if type(spec) == "table" and type(spec.vrr) == "number" then
    local yours = spec.sdrsaturation or (held[spec.output] or {}).sdrsaturation
    if not yours or yours <= 0 then spec = over(spec, { sdrsaturation = -spec.vrr }) end
  end
  local result = hyprland_monitor(spec)
  if type(spec) ~= "table" or type(spec.output) ~= "string" then return result end
  held[spec.output] = over(held[spec.output], spec)
  if spec.output == "" then
    catch_all = over(catch_all, spec)
    return result
  end
  local old
  for index = #made, 1, -1 do
    if made[index].output == spec.output then old = table.remove(made, index) end
  end
  made[#made + 1] = over(old, spec)
  return result
end

local function all_displays()
  return hl.get_monitors({ all = true }) or {}
end

-- A display's match in a rule, as Settings has it too (nova monitor): its
-- description, which follows it from one port or dock to the next; its
-- connector for the laptop's panel, and where another display's description
-- starts with this one's, as Hyprland's "desc:" would match both.
function displays.key(display, all)
  local description = display.description or ""
  if nova.internal(display.name) or description == "" then return display.name end
  for _, other in ipairs(all or {}) do
    if other.name ~= display.name and (other.description or ""):sub(1, #description) == description then
      return display.name
    end
  end
  return "desc:" .. description
end

-- Whether a rule's output names <display>, as Hyprland matches it.
local function names(output, display)
  if output:sub(1, 5) ~= "desc:" then return output == display.name end
  local wanted = output:sub(6):match("^%s*(.-)%s*$")
  local long = (display.description or "") .. " (" .. display.name .. ")"
  return long:sub(1, #wanted) == wanted
end

-- The last rule made for <display>, or nil.
local function rule_made(display)
  for index = #made, 1, -1 do
    if names(made[index].output, display) then return made[index] end
  end
end

-- -------------------------------------------------- the best mode and scale

local function preferred_mode(display)
  local modes = display.available_modes or {}
  for _, mode in ipairs(modes) do
    if mode.preferred then return mode end
  end
  -- The kernel lists the preferred mode first.
  return modes[1]
end

-- The preferred resolution at the best rate the display has there, as
-- "WxH@R"; nil where the preferred mode is that (59.94 and 60 are one rate).
function displays.best_mode(display)
  local preferred = preferred_mode(display)
  local best = preferred
  for _, mode in ipairs(display.available_modes or {}) do
    if mode.width == preferred.width and mode.height == preferred.height and mode.refresh_rate > best.refresh_rate + 0.5 then
      best = mode
    end
  end
  if best == preferred then return nil end
  return string.format("%dx%d@%s", best.width, best.height, (string.format("%.2f", best.refresh_rate):gsub("%.?0+$", "")))
end

local function gcd(a, b)
  while b ~= 0 do a, b = b, a % b end
  return a
end

-- The next scale up from <scale> that divides a mode into whole logical
-- pixels, in Hyprland's steps of 1/120.
local function usable(scale, width, height)
  local whole = gcd(width * 120, height * 120)
  local step = math.min(math.floor(scale * 120 + 0.5), whole)
  while whole % step ~= 0 do step = step + 1 end
  return step % 120 == 0 and step // 120 or step / 120
end

-- The scales Settings offers for a mode (nova monitor): 1, and the presets
-- above it that leave 720 logical lines or more.
local presets = { 1, 1.25, 1.5, 1.6, 2, 2.5, 3 }
function displays.scales(width, height)
  local out = {}
  for _, preset in ipairs(presets) do
    local scale = usable(preset, width, height)
    if scale ~= out[#out] and (scale == 1 or math.min(width, height) / scale >= 720) then out[#out + 1] = scale end
  end
  return out
end

-- The scale for a display at a <width>x<height> mode: the nearest to its
-- pixels to the inch over 110, a desktop display's, or 136 for one under 18",
-- seen from closer. One that does not say its size (a projector), or is a TV
-- (60 cm tall or more), is scaled by its lines instead: to 1080 or more.
function displays.scale_for(display, width, height)
  local scales = displays.scales(width, height)
  local mm_w, mm_h = display.physical_width or 0, display.physical_height or 0
  local inches = math.sqrt(mm_w ^ 2 + mm_h ^ 2) / 25.4
  local pick = 1
  -- An EDID may also give a shape (16x9 mm) for a size.
  if inches >= 10 and math.min(mm_w, mm_h) < 600 and math.abs((mm_w / mm_h) / (width / height) - 1) < 0.1 then
    local wanted = math.sqrt(width ^ 2 + height ^ 2) / inches / (inches < 18 and 136 or 110)
    for _, scale in ipairs(scales) do
      if math.abs(scale - wanted) < math.abs(pick - wanted) - 1e-9 then pick = scale end
    end
  else
    for _, scale in ipairs(scales) do
      if math.min(width, height) / scale >= 1080 then pick = scale end
    end
  end
  return pick
end

-- The catch-all's rule for <display> alone, worked out, or nil when it leaves
-- nothing to work out.
function displays.rule_for(display, all)
  -- Hyprland's stand-in for no display has no modes.
  local preferred = preferred_mode(display)
  if not preferred then return nil end
  local rule = copy(catch_all)
  rule.output = displays.key(display, all)
  local width, height = tostring(rule.mode):match("^(%d+)x(%d+)")
  if rule.mode == "preferred" then
    width, height = preferred.width, preferred.height
    rule.mode = displays.best_mode(display)
  elseif not width then
    width, height = display.width, display.height
  end
  if rule.scale == "auto" and tonumber(width) > 0 then
    rule.scale = displays.scale_for(display, tonumber(width), tonumber(height))
  end
  if rule.mode == nil then
    if rule.scale == catch_all.scale then return nil end
    rule.mode = "preferred"
  elseif rule.mode == catch_all.mode and rule.scale == catch_all.scale then
    return nil
  end
  return rule
end

-- ------------------------------------------------- sizes, as Hyprland has them

-- As C's float holds it: Hyprland keeps a scale in one.
local function as_float(x)
  return (string.unpack("f", string.pack("f", x)))
end

local function whole(v)
  return v == math.floor(v)
end

-- The scale Hyprland gives a display of <w>x<h> pixels for a rule's <scale>
-- (CMonitor::applyMonitorRule): one that does not divide the mode into whole
-- logical pixels becomes the nearest that does, in steps of 1/120.
function displays.real_scale(display, w, h, scale)
  scale = tonumber(scale)
  if not scale then
    -- "auto" is Hyprland's own guess, by the pixels to the inch.
    local mm_w, mm_h = display.physical_width or 0, display.physical_height or 0
    local ppi = math.sqrt(w ^ 2 + h ^ 2) / (math.sqrt(mm_w ^ 2 + mm_h ^ 2) / 25.4)
    scale = ppi > 200 and 2 or ppi > 140 and 1.5 or 1
  end
  scale = scale < 0.25 and 1 or as_float(scale)
  local function divides(by) return whole(w / by) and whole(h / by) end
  if divides(scale) then return scale end
  local step = math.floor(scale * 120 + 0.5)
  for off = 0, 89 do
    if divides((step + off) / 120) then return as_float((step + off) / 120) end
    if divides((step - off) / 120) then return as_float((step - off) / 120) end
  end
  return 1
end

-- A display's size by a rule, in logical pixels.
local function size_of(display, spec)
  local w, h = tostring(spec.mode):match("^(%d+)x(%d+)")
  if not w then
    local mode = spec.mode == "preferred" and preferred_mode(display) or display
    w, h = mode.width, mode.height
  end
  w, h = tonumber(w), tonumber(h)
  if w <= 0 or h <= 0 then return 0, 0 end
  local scale = displays.real_scale(display, w, h, spec.scale or display.scale)
  if (spec.transform or display.transform or 0) % 2 == 1 then w, h = h, w end
  return math.floor(w / scale + 0.5), math.floor(h / scale + 0.5)
end

local function point(position)
  local x, y = tostring(position):match("^(%-?%d+)x(%-?%d+)$")
  return tonumber(x), tonumber(y)
end

-- ----------------------------------------------------------- arrangement

-- Where the displays go, one arrangement for each set of displays that was
-- on as Settings made it, the latest first: a display's match to its "XxY".
-- toggles/hypr/display-settings.lua (nova monitor) gives them.
local arrangements = {}

function displays.arrangement(map)
  for _, position in pairs(map) do
    if not point(position) then return end
  end
  arrangements[#arrangements + 1] = map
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

-- One made just now in Settings: in place of the one for the same displays.
function displays.arrangement_kept(map)
  for index = #arrangements, 1, -1 do
    if same_displays(arrangements[index], map) then table.remove(arrangements, index) end
  end
  table.insert(arrangements, 1, map)
  displays.changed()
end

-- Where an arrangement puts the displays on, at the sizes they have now. In
-- Settings each stood edge to edge with another; one made larger since would
-- cover its neighbour, and one made smaller leave a gap the pointer cannot
-- cross. So, from the left, each goes against the one it was beside, over or
-- under: the one its edge is in line with, else the one it met, at the edge
-- that is the nearer, as one of the two may have another size since.
local function fitted(on, arrangement)
  local items = {}
  for _, entry in ipairs(on) do
    local w, h = size_of(entry.display, entry.spec)
    local x, y = point(arrangement[entry.key])
    items[#items + 1] = { key = entry.key, was_x = x, was_y = y, w = w, h = h }
  end
  table.sort(items, function(a, b)
    if a.was_x ~= b.was_x then return a.was_x < b.was_x end
    return a.was_y < b.was_y
  end)
  local at, top = {}, 0
  for index, item in ipairs(items) do
    local beside, under, over, beside_met, under_met
    local function right(a, b) return (not a or b.x + b.w > a.x + a.w) and b or a end
    local function lower(a, b) return (not a or b.y + b.h > a.y + a.h) and b or a end
    for before = 1, index - 1 do
      local other = items[before]
      local across, down = item.was_x - other.was_x, item.was_y - other.was_y
      if across > 0 and down == 0 then
        beside = right(beside, other)
      elseif across == 0 and down > 0 then
        under = lower(under, other)
      elseif across > 0 then
        local to_side = math.abs(across - other.w)
        local to_end = math.abs(math.abs(down) - (down > 0 and other.h or item.h))
        if to_side <= to_end then
          if down < other.h and -down < item.h then beside_met = right(beside_met, other) end
        elseif across < other.w then
          if down > 0 then under_met = lower(under_met, other)
          elseif not over or other.y < over.y then over = other end
        end
      end
    end
    if not beside and not under then beside, under = beside_met, under_met end
    item.x, item.y = item.was_x, item.was_y
    if beside then
      item.x, item.y = beside.x + beside.w, beside.y + item.was_y - beside.was_y
    elseif under then
      item.x, item.y = under.x + item.was_x - under.was_x, under.y + under.h
    elseif over then
      item.x, item.y = over.x + item.was_x - over.was_x, over.y - item.h
    end
    top = math.min(top, item.y)
  end
  -- From 0 down, as Settings keeps it.
  for _, item in ipairs(items) do
    at[item.key] = string.format("%dx%d", item.x, item.y - top)
  end
  return at
end

local function move(entry, position)
  if entry.spec.position == position then return end
  entry.spec = copy(entry.spec)
  entry.spec.position = position
  if entry.spec.output == "" then entry.spec.output = entry.key end
end

-- The place of a display whose rule names none, as Settings' do for one it did
-- not arrange: an earlier rule's for it (yours, perhaps by its connector), else
-- the catch-all's.
local function own_place(display)
  for index = #made, 1, -1 do
    if made[index].position and names(made[index].output, display) then return made[index].position end
  end
  return catch_all.position or "auto"
end

-- The displays that are on by their rules, each { display, key, rule, spec }:
-- the rule it goes by (one made for it, one worked out in <rules>, else the
-- catch-all) and the one that puts it in its place.
local function on_entries(all, rules)
  local on = {}
  for _, display in ipairs(all) do
    local rule = rule_made(display)
    for _, worked_out in ipairs(rule and {} or rules) do
      if names(worked_out.output, display) then rule = worked_out end
    end
    rule = rule or catch_all
    if preferred_mode(display) and rule.disabled ~= true and (rule.mirror or "") == "" then
      local entry = { display = display, key = displays.key(display, all), rule = rule, spec = rule }
      if not rule.position then move(entry, own_place(display)) end
      on[#on + 1] = entry
    end
  end
  return on
end

-- Each display where the arrangement kept for these very displays has it, or
-- the one for them and the fewest others, which are off now; where none holds
-- them all, where its rule does.
local function arrange(on)
  if #on < 2 then return end
  local best, fewest
  for _, arrangement in ipairs(arrangements) do
    local others, holds = -#on, true
    for _ in pairs(arrangement) do others = others + 1 end
    for _, entry in ipairs(on) do holds = holds and arrangement[entry.key] ~= nil end
    if holds and (not best or others < fewest) then best, fewest = arrangement, others end
  end
  if not best then return end
  local at = fitted(on, best)
  for _, entry in ipairs(on) do move(entry, at[entry.key]) end
end

-- No display covers another, which Hyprland calls an invalid layout. The one
-- that would goes where Hyprland puts a display with no place of its own,
-- right of the others. The laptop's panel stays, then the first by its match,
-- so that it is the same one every time.
local function unclash(on)
  table.sort(on, function(a, b)
    local a_panel, b_panel = nova.internal(a.display.name), nova.internal(b.display.name)
    if a_panel ~= b_panel then return a_panel end
    if a.key ~= b.key then return a.key < b.key end
    return a.display.name < b.display.name
  end)
  local taken = {}
  for _, entry in ipairs(on) do
    local x, y = point(entry.spec.position)
    if x then
      local w, h = size_of(entry.display, entry.spec)
      local covers = false
      for _, box in ipairs(taken) do
        covers = covers or (x < box.x + box.w and box.x < x + w and y < box.y + box.h and box.y < y + h)
      end
      if covers then
        move(entry, "auto")
      else
        taken[#taken + 1] = { x = x, y = y, w = w, h = h }
      end
    end
  end
end

-- Whether the pointer can go from one of two places to the other: it crosses
-- where their edges meet, not at a corner.
local function meet(a, b)
  local beside = a.y < b.y + b.h and b.y < a.y + a.h
  local under = a.x < b.x + b.w and b.x < a.x + a.w
  return beside ~= under and a.x <= b.x + b.w and b.x <= a.x + a.w and a.y <= b.y + b.h and b.y <= a.y + a.h
end

-- The last word: no display stands where the pointer cannot get to. A place
-- from Settings was beside displays that may be off now, and Hyprland's "auto"
-- is at the top right, which the others may not reach. Such a one goes right
-- of those in reach. Your own rules' places stay, gaps and all.
local function join(on)
  local near, far, right = {}, {}, 0
  local function place(entry, x, y, into)
    local w, h = size_of(entry.display, entry.spec)
    if w > 0 then into[#into + 1] = { entry = entry, x = x, y = y, w = w, h = h } end
    right = math.max(right, x + w)
  end
  for _, entry in ipairs(on) do
    local x, y = point(entry.spec.position)
    local settings = false
    for _, arrangement in ipairs(arrangements) do settings = settings or arrangement[entry.key] ~= nil end
    if x then place(entry, x, y, settings and far or near) end
  end
  for _, entry in ipairs(on) do
    if entry.spec.position == "auto" then place(entry, right, 0, far) end
  end
  if #near == 0 then near[1] = table.remove(far, 1) end
  table.sort(far, function(a, b) return a.x < b.x or a.x == b.x and a.y < b.y end)

  local seen, last, moved = 0, near[1], false
  while #far > 0 do
    while seen < #near do
      seen = seen + 1
      local from = near[seen]
      if from.x + from.w > last.x + last.w then last = from end
      for index = #far, 1, -1 do
        if meet(from, far[index]) then near[#near + 1] = table.remove(far, index) end
      end
    end
    local next = table.remove(far, 1)
    if next then
      next.x, next.y, moved = last.x + last.w, last.y, true
      near[#near + 1] = next
    end
  end
  -- All of them by their places then: "auto" would be right of one moved.
  for _, box in ipairs(moved and near or {}) do
    move(box.entry, string.format("%dx%d", box.x, box.y))
  end
end

-- ------------------------------------------------------- remembered modes

-- What was worked out for each display is kept for the next session and the
-- next plug, so that it lights at its best at once rather than switch a moment
-- later. By its match, with the catch-all it was worked out from.
displays.modes_file = nova.state .. "/display-modes.lua"
local modes_kept = 32

-- A value as Lua that gives it back.
local function dump(value)
  if type(value) ~= "table" then return string.format("%q", value) end
  local parts = {}
  for key, each in pairs(value) do parts[#parts + 1] = "[" .. dump(key) .. "]=" .. dump(each) end
  table.sort(parts)
  return "{" .. table.concat(parts, ",\n") .. "}"
end

local function write(path, value)
  local file = io.open(path .. ".new", "w")
  if not file then
    os.execute("mkdir -p " .. nova.quote(path:match("^(.*)/")))
    file = io.open(path .. ".new", "w")
  end
  if not file then return end
  file:write("return ", dump(value), "\n")
  file:close()
  os.rename(path .. ".new", path)
end

-- Read as data, with no globals; a file that is none is an empty table.
local function read(path)
  local chunk = loadfile(path, "t", {})
  local ok, found = false, nil
  if chunk then ok, found = pcall(chunk) end
  return ok and type(found) == "table" and found or {}
end

local remembered = {}
for _, entry in ipairs(read(displays.modes_file)) do
  if type(entry) == "table" and type(entry.output) == "string" and type(entry.mode) == "string" then
    remembered[#remembered + 1] = entry
  end
end

local function remember(rule)
  -- One known by its port alone is not the one on that port next time.
  if rule.output:sub(1, 5) ~= "desc:" and not nova.internal(rule.output) then return end
  local entry = { output = rule.output, mode = rule.mode, scale = rule.scale, from = dump(catch_all) }
  for index, old in ipairs(remembered) do
    if old.output == entry.output then
      if dump(old) == dump(entry) then return end
      table.remove(remembered, index)
      break
    end
  end
  table.insert(remembered, 1, entry)
  remembered[modes_kept + 1] = nil
  write(displays.modes_file, remembered)
end

-- The rules for the displays remembered that no rule of the config names.
local function remembered_rules()
  local out = {}
  for _, entry in ipairs(remembered) do
    local description = entry.output:match("^desc:(.*)$")
    local display = { name = description and "" or entry.output, description = description }
    if entry.from == dump(catch_all) and not rule_made(display) then
      out[#out + 1] = over(catch_all, { output = entry.output, mode = entry.mode, scale = entry.scale })
    end
  end
  return out
end

-- ---------------------------------------------------------------- settle

-- Settings, if open, reads the displays again: Hyprland tells of one that
-- comes or goes, but not of one moved or rescaled.
local function tell()
  hl.dispatch(hl.dsp.event("nova-displays"))
end

local first = true

-- Every display's rule worked out, and the displays put in their places. Sends
-- nothing where Hyprland holds these rules already, and all of them where it
-- does not, as it applies them together. Returns whether it sent any.
-- <gone>: a display unplugged, which Hyprland has on its list until after it
-- has told of it.
function displays.settle(gone)
  local all = {}
  for _, display in ipairs(all_displays()) do
    if not gone or display.name ~= gone.name then all[#all + 1] = display end
  end
  local rules, worked_out = first and remembered_rules() or {}, {}
  first = false
  for _, display in ipairs(all) do
    local rule = not rule_made(display) and displays.rule_for(display, all)
    if rule then
      rules[#rules + 1], worked_out[#worked_out + 1] = rule, rule
      remember(rule)
    end
  end
  local on = on_entries(all, worked_out)
  arrange(on)
  unclash(on)
  join(on)

  -- A rule made for a display wins over the worked-out ones, so it comes after.
  local sequence = rules
  table.move(made, 1, #made, #sequence + 1, sequence)
  for _, entry in ipairs(on) do
    if entry.spec ~= entry.rule then sequence[#sequence + 1] = entry.spec end
  end
  -- What Hyprland would hold after them. A display that comes is shown by its
  -- rule before this hears of it, and its place may be another's by now: until
  -- it is here, its rule says "auto".
  local after = copy(held)
  for _, spec in ipairs(sequence) do after[spec.output] = over(after[spec.output], spec) end
  for output, rule in pairs(copy(after)) do
    local here = output == "" or rule.disabled == true
    for _, entry in ipairs(on) do here = here or names(output, entry.display) end
    if not here and point(rule.position) then
      sequence[#sequence + 1] = over(rule, { position = "auto" })
      after[output] = sequence[#sequence]
    end
  end

  local differs = false
  for output, rule in pairs(after) do differs = differs or dump(rule) ~= dump(held[output] or {}) end
  if not differs then return false end
  for _, spec in ipairs(sequence) do send(spec) end
  tell()
  return true
end

-- A display's rule changed from outside (Settings, the lid, a wake), which
-- Settings is told of even where no display moves.
function displays.changed()
  if not displays.settle() then tell() end
end

-- ---------------------------------------------------------------- switches

-- The display on connector <name>, the rule it goes by, or would if it were
-- on, and its match.
local function found(name)
  local all = all_displays()
  for _, display in ipairs(all) do
    if display.name == name then
      local rule
      for _, spec in ipairs(made) do
        if names(spec.output, display) and spec.disabled ~= true then rule = spec end
      end
      return copy(rule or displays.rule_for(display, all) or catch_all), displays.key(display, all)
    end
  end
end

-- The rules from before the bar's Display menu switched a display off.
local before_off = {}

-- A display switched off or on for this session alone: the bar's Display menu.
function displays.switch(name, on)
  local rule, key = found(name)
  if not rule then return end
  if on then
    rule = before_off[key] or rule
    before_off[key] = nil
    rule.output, rule.disabled = key, false
  else
    before_off[key] = before_off[key] or rule
    rule = { output = key, disabled = true }
  end
  hl.monitor(rule)
  displays.changed()
end

-- As few digits as read back as that very number: 1.33333 for 160/120 would
-- be another scale to the rest of Nova.
local function exact(number)
  for digits = 1, 17 do
    local text = string.format("%." .. digits .. "g", number)
    if tonumber(text) == number then return text end
  end
end

-- The scale keys' and the bar's (nova-hyprland-monitor-scaling): the focused
-- display at the next scale "up" or "down", or at <to>, kept for it as
-- Settings keeps one. X11 apps follow.
function displays.rescale(to)
  local display = hl.get_active_monitor()
  local rule, key = found(display and display.name)
  if not rule or display.width <= 0 then return end
  local scale = tonumber(to) and usable(to, display.width, display.height)
  -- Hyprland gives the scale it has as a float: within a hundredth is the same.
  for _, offered in ipairs(scale and {} or displays.scales(display.width, display.height)) do
    if to == "up" and offered > display.scale + 0.01 then
      scale = offered
      break
    elseif to == "down" and offered < display.scale - 0.01 then
      scale = offered
    end
  end
  if not scale then return end
  rule.output, rule.scale, rule.disabled = key, scale, false
  hl.monitor(rule)
  displays.changed()
  hl.exec_cmd("nova-monitor remember " .. nova.quote(display.name) .. " scale " .. exact(scale) .. "; nova-hyprland-x11-scale")
end

-- The main display, by its match (Settings): the first workspace is its, and
-- the pointer starts on it.
local main
function displays.main(key)
  main = key
  hl.workspace_rule({ workspace = "1", monitor = key, default = true })
  -- At login alone, when no display is there yet.
  if #all_displays() == 0 then hl.config({ cursor = { default_monitor = key } }) end
end

hl.on("hyprland.start", function()
  if not main then return end
  -- Plugged in later, it does not take the pointer to itself.
  hl.config({ cursor = { default_monitor = "" } })
  local all = all_displays()
  for _, display in ipairs(all) do
    if display.enabled ~= false and displays.key(display, all) == main then return end
  end
  -- With the main display away, Hyprland starts the others at the second
  -- workspace, keeping the first for it.
  hl.dispatch(hl.dsp.focus({ workspace = "1" }))
end)

-- ------------------------------------------------------------- workspaces

-- A display's workspaces go back to it when it comes back, the one it showed
-- in view. Hyprland does that by the connector alone: a display back on
-- another port would be a new one, and another display on the old port get its
-- workspaces. So the ones that had to leave a display are remembered here by
-- its match; one moved by hand since stays where it was put.
--
-- Kept over a reload, for this Hyprland alone.
local where = {} -- workspace -> the key of the display it is on
local shown = {} -- display key -> the workspace it shows
local homes = {} -- workspace -> the key of the display it had to leave
local showed = {} -- key of a display that went -> the workspace it showed
local present = {} -- the keys of the displays on, as the last event left them
local mirrored = {} -- the keys of those that show another's picture

-- Whether <display> is to show another's picture, one that is on. It has no
-- workspaces then, like one that is gone.
local function mirrors(display, all)
  local rule = rule_made(display)
  for _, other in ipairs(rule and (rule.mirror or "") ~= "" and all or {}) do
    if other.name ~= display.name and other.enabled ~= false and names(rule.mirror, other) then return true end
  end
  return false
end

displays.state_file = (os.getenv("XDG_RUNTIME_DIR") or "/tmp") .. "/nova/display-workspaces.lua"
local instance = os.getenv("HYPRLAND_INSTANCE_SIGNATURE") or ""

local kept = read(displays.state_file)
if kept.instance == instance then homes, showed = kept.homes or {}, kept.showed or {} end

local function save()
  write(displays.state_file, { instance = instance, homes = homes, showed = showed })
end

-- The workspace as hl.dsp takes it: its number, or name:<name>.
local function workspace_id(workspace)
  local id = tonumber(workspace.id)
  return id and id > 0 and string.format("%d", id) or "name:" .. tostring(workspace.name)
end

-- Where each workspace is, and what each display shows.
local function look()
  local all = all_displays()
  present, where, mirrored = {}, {}, {}
  for _, display in ipairs(all) do
    local key = displays.key(display, all)
    if display.is_mirror then
      mirrored[key] = true
    elseif display.enabled ~= false then
      present[key] = true
      if display.active_workspace then shown[key] = workspace_id(display.active_workspace) end
    end
  end
  for _, workspace in ipairs(hl.get_workspaces() or {}) do
    if not workspace.special and workspace.monitor then
      where[workspace_id(workspace)] = displays.key(workspace.monitor, all)
    end
  end
end

-- A workspace moved to <display>: by Hyprland, as the one it was on went or
-- another came, or by hand.
function displays.workspace_moved(workspace, display)
  if workspace.special then return end
  local all = all_displays()
  local id, to = workspace_id(workspace), displays.key(display, all)
  local from = where[id]
  where[id] = to
  local from_is_on = false
  for _, each in ipairs(all) do
    from_is_on = from_is_on or (each.enabled ~= false and displays.key(each, all) == from and not mirrors(each, all))
  end
  if from and from ~= to and not from_is_on then
    -- Two displays going at once (a dock's) move one's workspaces through the
    -- other: the first display left is the one to go back to.
    homes[id] = homes[id] or from
    showed[from] = showed[from] or shown[from]
    save()
  elseif homes[id] and (homes[id] == to or present[to]) then
    -- Not one of Hyprland's moves to another display on the old port, which it
    -- makes before it tells of that display: those still go home.
    homes[id] = nil
    save()
  end
end

function displays.workspace_created(workspace)
  if workspace.special or not workspace.monitor then return end
  where[workspace_id(workspace)] = displays.key(workspace.monitor, all_displays())
end

function displays.workspace_shown(workspace)
  local display = workspace.monitor
  if workspace.special or not display or display.enabled == false then return end
  local all = all_displays()
  -- Not what Hyprland puts in its place as its own are taken from it.
  if not mirrors(display, all) then shown[displays.key(display, all)] = workspace_id(workspace) end
end

-- An empty workspace left behind goes, and one of its number made later is
-- another one. What Hyprland hands over as it goes has nothing left to read.
function displays.workspace_removed()
  local alive, changed = {}, false
  for _, workspace in ipairs(hl.get_workspaces() or {}) do alive[workspace_id(workspace)] = true end
  for id in pairs(where) do
    if not alive[id] then where[id] = nil end
  end
  for id in pairs(homes) do
    if not alive[id] then homes[id], changed = nil, true end
  end
  for key, id in pairs(showed) do
    if not alive[id] then showed[key], changed = nil, true end
  end
  if changed then save() end
end

-- A display plugged in, or with its own picture again: the workspaces that had
-- to leave it go back, and the one it showed is shown again.
function displays.bring_back(display)
  if display.is_mirror then return end
  local key = displays.key(display, all_displays())
  local was, changed = showed[key], false
  showed[key] = nil
  for _, workspace in ipairs(hl.get_workspaces() or {}) do
    local id = workspace_id(workspace)
    if homes[id] == key then
      homes[id], changed = nil, true
      if workspace.monitor and workspace.monitor.name ~= display.name then
        hl.dispatch(hl.dsp.workspace.move({ workspace = id, monitor = display.name }))
      end
    end
  end
  if was then
    changed = true
    local active = display.active_workspace
    for _, workspace in ipairs(hl.get_workspaces() or {}) do
      if workspace_id(workspace) == was and workspace.monitor and workspace.monitor.name == display.name
          and not (active and workspace_id(active) == was) then
        display:set_workspace(was)
      end
    end
  end
  if changed then save() end
  look()
end

-- Hyprland leaves the keys with the window that had them on a display that
-- went, though its workspace is out of sight on another now: they go to the
-- window last used on the one in sight, or where there is none, that one's
-- workspace is shown.
local function keys_in_sight()
  local window, display = hl.get_active_window(), hl.get_active_monitor()
  local here = display and display.active_workspace
  if not here or (window and window.workspace and window.workspace.active) then return end
  local to = here.last_window or window
  if to then hl.dispatch(hl.dsp.focus({ window = to })) end
end

-- ------------------------------------------------------------------ watch

look()
hl.on("monitor.added", function(display)
  displays.settle()
  displays.bring_back(display)
end)
-- All that Hyprland tells of a display that begins or ends to show another's
-- picture. It is taken up once Hyprland is done with it.
hl.on("monitor.layout_changed", function()
  local all = all_displays()
  for _, display in ipairs(all) do
    local key = displays.key(display, all)
    if display.is_mirror then
      mirrored[key] = true
    elseif mirrored[key] then
      local name = display.name
      mirrored[key] = nil
      hl.timer(function()
        for _, each in ipairs(all_displays()) do
          if each.name == name and each.enabled ~= false then displays.bring_back(each) end
        end
      end, { timeout = 50, type = "oneshot" })
    end
  end
end)
hl.on("monitor.removed", function(display)
  local key = displays.key(display, all_displays())
  present[key], mirrored[key] = nil, nil
  -- Told of one switched off by its rule too, which is still plugged in.
  local rule = rule_made(display)
  displays.settle(not (rule and rule.disabled) and display or nil)
  -- Once a menu that was open there has let go of them.
  hl.timer(keys_in_sight, { timeout = 200, type = "oneshot" })
end)
hl.on("workspace.move_to_monitor", displays.workspace_moved)
hl.on("workspace.created", displays.workspace_created)
hl.on("workspace.removed", displays.workspace_removed)
hl.on("workspace.active", displays.workspace_shown)

return displays
