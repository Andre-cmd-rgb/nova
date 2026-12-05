-- The display rules the config makes (hl.monitor), noted from its first
-- line on for data/hypr/displays.lua. bootstrap.lua, which
-- ~/.config/hypr/hyprland.lua runs before anything else, requires this, so a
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
--   rules.real       Hyprland's own hl.monitor, which makes a rule without
--                    noting it (displays.lua's worked-out rules); nil where
--                    there is no hl.monitor to wrap

local rules = { made = {}, catch_all = nil }

local function copy(table_)
  local out = {}
  for key, value in pairs(table_) do out[key] = value end
  return out
end

function rules.note(spec)
  if type(spec) ~= "table" then return end
  if spec.output == nil or spec.output == "" then
    rules.catch_all = copy(spec)
    return
  end
  for index = #rules.made, 1, -1 do
    if rules.made[index].output == spec.output then table.remove(rules.made, index) end
  end
  rules.made[#rules.made + 1] = copy(spec)
end

if type(hl) == "table" and type(hl.monitor) == "function" then
  rules.real = hl.monitor
  hl.monitor = function(spec, ...)
    rules.note(spec)
    return rules.real(spec, ...)
  end
end

return rules
