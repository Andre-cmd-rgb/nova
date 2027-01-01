-- The display rules the config makes (hl.monitor), noted from its first
-- line on for data/hypr/displays.lua. bootstrap.lua, which
-- ~/.config/nova/hypr/hyprland.lua runs before anything else, requires this, so a
-- rule of yours made before Nova's defaults load (a hyprland.lua that loads
-- hypr.monitors first) counts as much as one made after. Rules given later
-- through hyprctl eval, which runs in the same Lua state, are noted too.
--
--   rules.made       the rules for one display (by its connector, or
--                    "desc:"), in the order Hyprland has them: a rule made
--                    again for the same output takes the old one's place,
--                    last, as in Hyprland, so the bar switching a display off
--                    and on leaves one rule, not one for each time
--   rules.catch_all  the last catch-all (output ""), or nil
--   rules.held       every rule Hyprland holds, by its output: the config's
--                    and Nova's own (rules.send), each as Hyprland keeps it
--   rules.send       makes a rule of Nova's own (displays.lua's worked-out
--                    and placed ones) without noting it as made
--
-- A rule made again for the same output is the old one with the keys the
-- new one names changed, as Hyprland makes it: a key it leaves out keeps the
-- old value. So a rule that turns a display back on says disabled = false.
--   rules.real       Hyprland's own hl.monitor; nil where there is no
--                    hl.monitor to wrap

local rules = { made = {}, catch_all = nil, held = {} }

local function copy(table_)
  local out = {}
  for key, value in pairs(table_) do out[key] = value end
  return out
end

-- A rule Hyprland takes: a table with an output, a string (or a number,
-- which Lua turns into one). Anything else it refuses, and makes no rule.
local function taken(spec)
  return type(spec) == "table" and (type(spec.output) == "string" or type(spec.output) == "number")
end

-- <spec> as Hyprland holds it now: over the rule it held for that output.
local function hold(spec)
  if not taken(spec) then return end
  local output = tostring(spec.output)
  local rule = copy(rules.held[output] or {})
  for key, value in pairs(spec) do rule[key] = value end
  rule.output = output
  rules.held[output] = rule
end

function rules.note(spec)
  if not taken(spec) then return end
  local output = tostring(spec.output)
  local rule
  if output == "" then
    rule = copy(rules.catch_all or {})
  else
    for index = #rules.made, 1, -1 do
      if rules.made[index].output == output then rule = table.remove(rules.made, index) end
    end
    rule = rule or {}
  end
  for key, value in pairs(spec) do rule[key] = value end
  rule.output = output
  if output == "" then rules.catch_all = rule else rules.made[#rules.made + 1] = rule end
end

-- Noted once Hyprland has taken it: a call that fails makes no rule.
if type(hl) == "table" and type(hl.monitor) == "function" then
  rules.real = hl.monitor
  hl.monitor = function(spec, ...)
    local results = table.pack(rules.real(spec, ...))
    rules.note(spec)
    hold(spec)
    return table.unpack(results, 1, results.n)
  end
  rules.send = function(spec)
    local results = table.pack(rules.real(spec))
    hold(spec)
    return table.unpack(results, 1, results.n)
  end
end

return rules
