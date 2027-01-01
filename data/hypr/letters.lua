-- Some keys are bound by their place, so that they are the same ones on every
-- keyboard: the numbers, - and = (code:10 to code:21), and the one right of the
-- full stop (code:61). On a few layouts such a place types a letter, or the
-- comma, that another shortcut is on, and one press would do both. The letter's
-- shortcut has the keys then, and the other none until it is given some in
-- Settings.

local typed = {
  ["de:neo"] = { ["61"] = "J" },
  ["fr:bepo"] = { ["61"] = "F" },
  ["fr:bepo_afnor"] = { ["61"] = "F" },
  ["fr:bepo_latin9"] = { ["61"] = "F" },
  ["fr:bre"] = { ["61"] = "COMMA" },
  ["fr:dvorak"] = { ["61"] = "J" },
  ["fr:ergol"] = { ["61"] = "K" },
  ["fr:ergol_iso"] = { ["61"] = "K" },
  ["iq:ku_f"] = { ["61"] = "COMMA" },
  ["ir:ku_f"] = { ["61"] = "COMMA" },
  ["kz:latin"] = { ["15"] = "COMMA" },
  ["lt:ibm"] = { ["15"] = "COMMA" },
  ["lt:lekp"] = { ["13"] = "COMMA", ["14"] = "F", ["16"] = "W" },
  ["lt:lekpa"] = { ["13"] = "COMMA", ["14"] = "F", ["16"] = "W" },
  ["lt:ratise"] = { ["17"] = "COMMA", ["20"] = "W" },
  ["lt:std"] = { ["15"] = "COMMA", ["21"] = "X" },
  ["lv:ergonomic"] = { ["21"] = "F" },
  ["sy:ku_f"] = { ["61"] = "COMMA" },
  ["tr:f"] = { ["61"] = "COMMA" },
  ["tr:ku_f"] = { ["61"] = "COMMA" },
  ["ua:crh"] = { ["20"] = "X" },
  ["ua:crh_f"] = { ["20"] = "X", ["61"] = "COMMA" },
  ["us:dvorak-l"] = { ["13"] = "P", ["14"] = "F", ["16"] = "L", ["17"] = "J" },
  ["us:dvorak-r"] = { ["14"] = "J", ["15"] = "L", ["17"] = "F", ["18"] = "P" },
}

-- The layout keys are matched against: the first.
local function first(option)
  return tostring(hl.get_config("input." .. option) or ""):match("^[^,]*")
end
local letters = typed[first("kb_layout") .. ":" .. first("kb_variant")]
if not letters then return end

local taken = {}
for _, shortcut in ipairs(nova.shortcuts) do
  if shortcut.bound then taken[nova.combo(shortcut.bound):upper()] = true end
end
for _, shortcut in ipairs(nova.shortcuts) do
  local keys, placed = (shortcut.bound or ""):gsub("code:(%d+)", letters)
  if placed > 0 and keys ~= shortcut.bound and taken[nova.combo(keys):upper()] then
    shortcut.handle:unbind()
    shortcut.bound = false
  end
end
