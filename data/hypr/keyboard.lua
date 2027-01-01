-- The computer's keyboard layout, as its installer wrote it down. The session
-- (input.lua) and the login greeter both read it here, so a password is typed
-- on the same keys at both. nova-input uses M.chosen for the layouts chosen in
-- Settings.

local M = {}

-- The last line of <path> that <read> makes something of.
local function last(path, read)
  local found
  local file = io.open(path)
  for line in file and file:lines() or function() end do found = read(line) or found end
  if file then file:close() end
  return found
end

-- A setting in /etc/vconsole.conf, without its quotes and comment.
local function vconsole(name)
  return last("/etc/vconsole.conf", function(line)
    local value = line:match("^%s*" .. name .. "%s*=%s*(.-)%s*$")
    return value and value:gsub("%s+#.*$", ""):gsub('^"(.*)"$', "%1"):gsub("^'(.*)'$", "%1")
  end)
end

-- The same for X11, where CachyOS's installer for the terminal writes the
-- layout alone: XKBLAYOUT is XkbLayout there.
local function x11(name)
  return last("/etc/X11/xorg.conf.d/00-keyboard.conf", function(line)
    local option, value = line:match('^%s*[Oo]ption%s+"(%w+)"%s+"(.-)"')
    return option and option:upper() == name and value or nil
  end)
end

-- What systemd takes the console's own keymap for, where nothing else is said.
local function from_keymap()
  local keymap, found = vconsole("KEYMAP"), {}
  last("/usr/share/systemd/kbd-model-map", function(line)
    local words = {}
    for word in line:gmatch("%S+") do words[#words + 1] = word end
    if words[1] == keymap then
      found = { XKBLAYOUT = words[2], XKBVARIANT = words[4]:gsub("^%-$", ""), XKBOPTIONS = words[5]:gsub("^%-$", "") }
    end
  end)
  return function(name) return found[name] end
end

-- Layouts that cannot type Latin letters; a variant that cannot, of one that
-- can ("us:rus"); and with a dash, one that can, of one that cannot. nova input
-- reads this line too.
local NON_LATIN = "af am ara bd bg bt by eg et ge gn gr il in iq ir kg kh kz la lk ma mk mm mn mv my np pk rs ru sy th tj tz ua uz al:veqilharxhi az:cyrillic br:rus brai ca:ike cn:mon_manchu_galik cn:mon_todo_galik cn:mon_trad cn:mon_trad_galik cn:mon_trad_manchu cn:mon_trad_todo cn:mon_trad_xibe cn:tib cn:tib_asciinum cn:ug cz:rus cz:ucw de:ru dz:ar dz:ber fr:geo id:javanese id:melayu-phonetic id:melayu-phoneticx id:pegon-phonetic ie:ogam it:geo jp:kana jp:mac lv:modern-cyr me:cyrillic me:cyrillicalternatequotes me:cyrillicyz ph:capewell-dvorak-bay ph:capewell-qwerf2k6-bay ph:colemak-bay ph:dvorak-bay ph:qwerty-bay pl:ru_phonetic_dvorak se:rus se:swl us:chr us:rus -by:latin -in:eng -in:mara -iq:ku -iq:ku_alt -iq:ku_f -ir:ku -ir:ku_alt -ir:ku_f -kz:latin -lk:us -ma:french -ma:rif -mm:mara -rs:latin -rs:latinalternatequotes -rs:latinunicode -rs:latinunicodeyz -rs:latinyz -ru:cv_latin -ru:ruchey_en -sy:ku -sy:ku_alt -sy:ku_f -ua:crh -ua:crh_alt -ua:crh_f -uz:latin"
local non_latin = {}
for code in NON_LATIN:gmatch("%S+") do
  non_latin[code] = true
end
local function without_latin(layout, variant)
  local name = layout .. ":" .. (variant or "")
  return (non_latin[layout] or non_latin[name]) and not non_latin["-" .. name]
end

-- Hyprland matches keys against the first layout, whichever is in use, so with
-- a non-Latin one first SUPER + W would do nothing. US goes first then: the one
-- among them, else one more.
local function latin_first(layouts, variants)
  if not without_latin(layouts[1], variants[1]) then return end
  local variant = ""
  for i, layout in ipairs(layouts) do
    if layout == "us" and not without_latin(layout, variants[i]) then
      table.remove(layouts, i)
      variant = table.remove(variants, i)
      break
    end
  end
  table.insert(layouts, 1, "us")
  table.insert(variants, 1, variant)
end

local function split(list)
  local out = {}
  for word in (list .. ","):gmatch("([^,]*),") do out[#out + 1] = word:match("^%s*(.-)%s*$") end
  return out
end

-- { layout, variant, options }. Two layouts are switched as the installer has
-- it, else with Left Alt + Right Alt.
function M.layout()
  local read = (vconsole("XKBLAYOUT") or "") ~= "" and vconsole or (x11("XKBLAYOUT") or "") ~= "" and x11 or from_keymap()
  local layouts, variants = split(read("XKBLAYOUT") or "us"), split(read("XKBVARIANT") or "")
  for i = 1, #layouts do variants[i] = variants[i] or "" end
  latin_first(layouts, variants)
  local options = read("XKBOPTIONS") or ""
  if #layouts > 1 and not ("," .. options):find(",grp:", 1, true) then
    options = options .. (options ~= "" and "," or "") .. "grp:alts_toggle"
  end
  return { layout = table.concat(layouts, ","), variant = table.concat(variants, ",", 1, #layouts), options = options }
end

-- Hyprland's input settings for the layouts chosen in Settings (nova input): a
-- list of layouts, one of their variants, and the grp: option that switches
-- between them ("" for none, nil for what is set already, else both Alts). US
-- goes ahead of a non-Latin first one, as above; other options are kept.
function M.chosen(layouts, variants, switch)
  latin_first(layouts, variants)
  local options, kept = {}, nil
  for option in tostring(hl.get_config("input.kb_options") or ""):gmatch("[^,]+") do
    if option:match("^grp:") then
      kept = kept or option
    else
      options[#options + 1] = option
    end
  end
  if switch == nil then switch = kept or "grp:alts_toggle" end
  if switch ~= "" and #layouts > 1 then options[#options + 1] = switch end
  return {
    kb_layout = table.concat(layouts, ","),
    kb_variant = table.concat(variants, ","),
    kb_options = table.concat(options, ","),
  }
end

return M
