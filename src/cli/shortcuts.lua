-- Nova's keyboard shortcuts, for `nova shortcuts` and Settings → Keyboard
-- Shortcuts: read from the Hyprland config itself, and changed in the file
-- Nova reads before it binds them (~/.config/nova/hypr/shortcuts.lua).
--
--   lua shortcuts.lua                   every shortcut, by section, as text
--   lua shortcuts.lua --json            the same as JSON, for Settings
--   lua shortcuts.lua set <id> <keys>   a shortcut on other keys
--   lua shortcuts.lua off <id>          a shortcut turned off
--   lua shortcuts.lua reset <id>        a shortcut back on the keys it comes with
--   lua shortcuts.lua reset --all       every one of them
--
-- A shortcut's <id> is its name in data/hypr/keys ("close-window"), or the
-- keys it has now, or else the keys it comes with.
--
-- The config is run here with a stand-in for Hyprland's `hl` that writes down
-- the keys bound and unbound, so what is listed is what Hyprland has: Nova's
-- keys, your changes to them, and the keys of your own config.

local home = os.getenv("HOME") or ""
local plain_require = require
local config = (os.getenv("NOVA_PATH") or "/usr/share/nova") .. "/default/hypr/hyprland.lua"

-- ---- JSON -----------------------------------------------------------------

local function json(value)
  local kind = type(value)
  if kind == "string" then
    return '"' .. value:gsub('[%c"\\]', function(char)
      if char == '"' then return '\\"' end
      if char == "\\" then return "\\\\" end
      if char == "\n" then return "\\n" end
      if char == "\t" then return "\\t" end
      return string.format("\\u%04x", char:byte())
    end) .. '"'
  end
  if kind == "number" or kind == "boolean" then return tostring(value) end
  if kind ~= "table" then return "null" end
  -- A table with a first element, or marked as one, is a list.
  if value[1] ~= nil or getmetatable(value) == "list" then
    local parts = {}
    for index, item in ipairs(value) do parts[index] = json(item) end
    return "[" .. table.concat(parts, ",") .. "]"
  end
  local names = {}
  for name in pairs(value) do names[#names + 1] = name end
  table.sort(names)
  local parts = {}
  for _, name in ipairs(names) do parts[#parts + 1] = json(name) .. ":" .. json(value[name]) end
  return "{" .. table.concat(parts, ",") .. "}"
end

local function list(items)
  return setmetatable(items or {}, { __metatable = "list" })
end

-- A value as one shell word.
local function quote(value)
  return "'" .. tostring(value):gsub("'", "'\\''") .. "'"
end

-- ---- the config, run with a stand-in for hl ----------------------------------

-- Every bind made, in order: { keys, description, options, live, submap }.
local binds = {}
-- The keyboard layout the config sets, the first of which Hyprland matches
-- keys against.
local layout = { layout = "", variant = "", model = "", options = "" }

local function stand_in()
  -- What the rest of hl gives: anything called or looked up in it is it
  -- again, and it has no list to loop over.
  local nothing
  nothing = setmetatable({}, {
    __index = function(_, name) if type(name) == "string" then return nothing end end,
    __call = function() return nothing end,
  })
  -- hl.dsp.window.close() and the like: a dispatcher, a plain table.
  local function dispatchers()
    return setmetatable({}, {
      __index = function() return dispatchers() end,
      __call = function() return {} end,
    })
  end
  local in_submap = false
  hl = setmetatable({
    dsp = dispatchers(),
    bind = function(keys, _, options)
      local entry = {
        keys = tostring(keys),
        description = type(options) == "table" and options.description or nil,
        options = type(options) == "table" and options or {},
        live = true,
        submap = in_submap,
      }
      binds[#binds + 1] = entry
      return { entry = entry, unbind = function() entry.live = false end, remove = function() entry.live = false end }
    end,
    -- Every bind of the same keys, as Hyprland unbinds them.
    unbind = function(keys)
      local wanted = nova and nova.combo(keys):upper() or tostring(keys):upper()
      for _, entry in ipairs(binds) do
        if entry.live and not entry.submap and (nova and nova.combo(entry.keys):upper() or entry.keys:upper()) == wanted then
          entry.live = false
        end
      end
    end,
    -- A submap's binds are made at once, and are no shortcuts.
    define_submap = function(...)
      for index = 1, select("#", ...) do
        local make = select(index, ...)
        if type(make) == "function" then
          in_submap = true
          pcall(make)
          in_submap = false
        end
      end
    end,
    config = function(settings)
      local input = type(settings) == "table" and settings.input
      if type(input) == "table" then
        if type(input.kb_layout) == "string" then layout.layout = input.kb_layout end
        if type(input.kb_variant) == "string" then layout.variant = input.kb_variant end
        if type(input.kb_model) == "string" then layout.model = input.kb_model end
        if type(input.kb_options) == "string" then layout.options = input.kb_options end
      end
    end,
    -- Of what it asks for, only the keyboard's layout is known here.
    get_config = function(name) return layout[tostring(name):match("^input%.kb_(%a+)$")] end,
  }, { __index = function() return nothing end })
end

-- The first mistake in the config, as Lua says it: its file, line and what.
local mistake

-- Hyprland's require: a file with a mistake is noted and the rest goes on,
-- and a path with a * in it is every file it matches.
local function careful_require(name)
  if name:sub(1, 1) ~= "/" then
    local there, missing = package.searchpath(name, package.path)
    if not there then error("module '" .. name .. "' not found" .. missing, 2) end
  end
  local files = { name }
  if name:find("*", 1, true) then
    files = {}
    local found = io.popen("ls -d -- " .. quote(name):gsub("%*", "'*'") .. " 2>/dev/null")
    for path in found:lines() do files[#files + 1] = path end
    found:close()
    if #files == 0 then error("module '" .. name .. "' not found", 2) end
  end
  local out
  for _, each in ipairs(files) do
    local ok, result = pcall(each:sub(1, 1) == "/" and dofile or plain_require, each)
    if ok then out = result else mistake = mistake or tostring(result) end
  end
  return out == nil and {} or out
end

-- Runs the config; what it prints goes nowhere, as in Hyprland. Returns what
-- is wrong with it: the keys bound all the same are listed.
local function run_config()
  local there = io.open(config)
  if not there then return "There is no Hyprland config at " .. config .. "." end
  there:close()
  stand_in()
  local print_was = print
  print, require = function() end, careful_require
  local ok, failure = pcall(dofile, config)
  print, require = print_was, plain_require
  if not ok then mistake = mistake or tostring(failure) end
  return mistake and "Your Hyprland config has a mistake: " .. mistake
end

-- ---- the keyboard ----------------------------------------------------------

-- The keymap of the config's first layout, as xkbcli compiles it: each
-- keycode's first symbol, the same by name (in capitals), every symbol on
-- the keyboard, and for one typed with Shift or AltGr, the first symbol of
-- its key. Hyprland matches a bind's key against the first symbol of the key
-- pressed, in the first layout.
local level1, level1_names, known_symbols, typed_on = {}, {}, {}, {}

local function read_keymap()
  local first = layout.layout:match("^[^,]*") or ""
  local variant = layout.variant:match("^[^,]*") or ""
  local command = "xkbcli compile-keymap"
  if first:match("^[%w_-]+$") then command = command .. " --layout " .. first end
  if variant:match("^[%w_-]+$") then command = command .. " --variant " .. variant end
  if layout.model:match("^[%w_-]+$") then command = command .. " --model " .. layout.model end
  if layout.options:match("^[%w_:,+-]+$") then command = command .. " --options " .. layout.options end
  local keymap = io.popen(command .. " </dev/null 2>/dev/null")
  if not keymap then return end
  local codes, aliases, firsts = {}, {}, {}
  local section, key, block
  for line in keymap:lines() do
    if line:find("xkb_keycodes", 1, true) then
      section = "codes"
    elseif line:find("xkb_symbols", 1, true) then
      section = "symbols"
    elseif line:find("xkb_types", 1, true) or line:find("xkb_compat", 1, true) then
      section = nil
    elseif section == "codes" then
      local name, number = line:match("^%s*<([^>]+)>%s*=%s*(%d+)%s*;")
      if name then codes[name] = tonumber(number) end
      local alias, real = line:match("^%s*alias%s*<([^>]+)>%s*=%s*<([^>]+)>%s*;")
      if alias then aliases[alias] = real end
    elseif section == "symbols" then
      local start = line:match("^%s*key%s*<([^>]+)>")
      if start then key, block = start, "" end
      if key then
        block = block .. " " .. line
        -- "{ [ comma, less ] }" on one line, or "symbols[1]= [ F2, ... ]".
        local symbols = block:match("[{=]%s*%[([^%]]*)%]")
        if symbols then
          local index = 0
          for symbol in symbols:gmatch("[^,%s]+") do
            index = index + 1
            if index == 1 then firsts[key] = symbol end
            if symbol ~= "NoSymbol" then
              known_symbols[symbol:upper()] = symbol
              if index > 1 and not typed_on[symbol:upper()] then typed_on[symbol:upper()] = firsts[key] end
            end
          end
          key = nil
        elseif block:find("};", 1, true) then
          key = nil
        end
      end
    end
  end
  keymap:close()
  for name, symbol in pairs(firsts) do
    local code = codes[name] or codes[aliases[name] or ""]
    if code and symbol ~= "NoSymbol" then
      level1[code] = symbol
      level1_names[symbol:upper()] = symbol
    end
  end
end

-- Names xkb gives the same symbol: Page_Up is Prior.
local same_symbol = { PAGE_UP = "PRIOR", PAGE_DOWN = "NEXT", KP_PAGE_UP = "KP_PRIOR", KP_PAGE_DOWN = "KP_NEXT" }

-- A key as one word, whichever way it is written: a keycode as its first
-- symbol, everything in capitals. Two binds of the same modifiers and word
-- are the same keys.
local function key_word(key)
  local code = key:match("^[Cc][Oo][Dd][Ee]:(%d+)$")
  if code then
    local symbol = level1[tonumber(code)]
    if not symbol then return "CODE:" .. code end
    key = symbol
  end
  return same_symbol[key:upper()] or key:upper()
end

-- "SUPER + SHIFT + code:59" as its modifiers, its key, and both as one
-- word to compare ("SUPER + SHIFT + COMMA").
local function parse(keys)
  local combo = nova and nova.combo(keys) or tostring(keys)
  local modifiers, words = {}, {}
  local held = { SUPER = true, SHIFT = true, CTRL = true, ALT = true, CAPS = true, MOD2 = true, MOD3 = true, MOD5 = true }
  for word in combo:gmatch("[^+]+") do
    local part = word:match("^%s*(.-)%s*$")
    if held[part] then modifiers[#modifiers + 1] = part else words[#words + 1] = part end
  end
  local same = {}
  for _, modifier in ipairs(modifiers) do same[#same + 1] = modifier end
  for _, word in ipairs(words) do same[#same + 1] = key_word(word) end
  return { combo = combo, modifiers = modifiers, keys = words, same = table.concat(same, " + ") }
end

-- ---- key caps ----------------------------------------------------------------

local modifier_caps = { SUPER = "Super", SHIFT = "Shift", CTRL = "Ctrl", ALT = "Alt", CAPS = "Caps Lock", MOD2 = "Num Lock", MOD3 = "Mod3", MOD5 = "AltGr" }

local key_caps = {
  RETURN = "Return", KP_ENTER = "Enter", SPACE = "Space", TAB = "Tab", ISO_LEFT_TAB = "Tab", ESCAPE = "Esc",
  BACKSPACE = "Backspace", DELETE = "Delete", INSERT = "Insert", HOME = "Home", END = "End",
  PRIOR = "Page Up", PAGE_UP = "Page Up", NEXT = "Page Down", PAGE_DOWN = "Page Down",
  LEFT = "←", RIGHT = "→", UP = "↑", DOWN = "↓",
  PRINT = "Print", PAUSE = "Pause", SCROLL_LOCK = "Scroll Lock", MENU = "Menu",
  COMMA = ",", PERIOD = ".", SLASH = "/", BACKSLASH = "\\", MINUS = "-", EQUAL = "=",
  SEMICOLON = ";", APOSTROPHE = "'", GRAVE = "`", BRACKETLEFT = "[", BRACKETRIGHT = "]", LESS = "<",
  XF86AUDIORAISEVOLUME = "Volume Up", XF86AUDIOLOWERVOLUME = "Volume Down", XF86AUDIOMUTE = "Mute",
  XF86AUDIOMICMUTE = "Mic Mute", XF86MONBRIGHTNESSUP = "Brightness Up", XF86MONBRIGHTNESSDOWN = "Brightness Down",
  XF86KBDBRIGHTNESSUP = "Keyboard Light Up", XF86KBDBRIGHTNESSDOWN = "Keyboard Light Down",
  XF86KBDLIGHTONOFF = "Keyboard Light", XF86TOUCHPADTOGGLE = "Touchpad", XF86TOUCHPADON = "Touchpad On",
  XF86TOUCHPADOFF = "Touchpad Off", XF86AUDIONEXT = "Next", XF86AUDIOPREV = "Previous", XF86AUDIOPLAY = "Play",
  XF86AUDIOPAUSE = "Pause", XF86AUDIOSTOP = "Stop", XF86EJECT = "Eject", XF86CALCULATOR = "Calculator",
  XF86POWEROFF = "Power", XF86WLAN = "Wi-Fi", XF86RFKILL = "Airplane Mode", XF86FAVORITES = "Star",
  ["MOUSE_DOWN"] = "Scroll Down", ["MOUSE_UP"] = "Scroll Up", ["MOUSE_LEFT"] = "Scroll Left", ["MOUSE_RIGHT"] = "Scroll Right",
  ["MOUSE:272"] = "Click", ["MOUSE:273"] = "Right Click", ["MOUSE:274"] = "Middle Click",
}
-- The same buttons held to drag (a bind with `mouse`).
local drag_caps = { ["MOUSE:272"] = "Drag", ["MOUSE:273"] = "Right Drag", ["MOUSE:274"] = "Middle Drag" }

-- A letter with an accent, as the keymap names it ("igrave", "Ccedilla"),
-- as it is printed on the key: the capital, then the accent's combining mark.
local accents = {
  grave = "\u{300}", acute = "\u{301}", circumflex = "\u{302}", tilde = "\u{303}",
  diaeresis = "\u{308}", ring = "\u{30A}", cedilla = "\u{327}", caron = "\u{30C}",
}
-- And other symbols a layout puts where US has punctuation.
local printed = {
  ssharp = "ß", degree = "°", section = "§", masculine = "º", ordfeminine = "ª", sterling = "£",
  plus = "+", asterisk = "*", numbersign = "#", dollar = "$", exclam = "!", question = "?",
  quotedbl = "\"", ampersand = "&", parenleft = "(", parenright = ")", colon = ":", underscore = "_",
  dead_circumflex = "^", dead_acute = "´", dead_grave = "`", dead_diaeresis = "¨", dead_tilde = "~",
  asciicircum = "^", asciitilde = "~", greater = ">", bar = "|", at = "@",
}

local function symbol_cap(symbol)
  if printed[symbol] then return printed[symbol] end
  local letter, accent = symbol:match("^(%a)(%l+)$")
  if letter and accents[accent] then return letter:upper() .. accents[accent] end
  return nil
end

local function key_cap(key, dragged)
  local word = key_word(key)
  if dragged and drag_caps[word] then return drag_caps[word] end
  if key_caps[word] then return key_caps[word] end
  -- The symbol as the keymap spells it, else as written.
  local symbol = known_symbols[word] or key
  local code = key:match("^[Cc][Oo][Dd][Ee]:(%d+)$")
  if code then symbol = level1[tonumber(code)] or ("Key " .. code) end
  if #symbol == 1 then return symbol:upper() end
  if symbol_cap(symbol) then return symbol_cap(symbol) end
  local other = symbol:match("^XF86(.+)$")
  if other then return (other:gsub("(%l)(%u)", "%1 %2")) end
  return (symbol:gsub("_", " "):gsub("^%l", string.upper))
end

local function caps(keys, dragged)
  local parsed = parse(keys)
  local out = list()
  for _, modifier in ipairs(parsed.modifiers) do out[#out + 1] = modifier_caps[modifier] or modifier end
  for _, key in ipairs(parsed.keys) do out[#out + 1] = key_cap(key, dragged) end
  return out
end

local function caps_text(keys, dragged)
  return table.concat(caps(keys, dragged), " + ")
end

-- ---- Nova's shortcuts, and the others --------------------------------------

local function is_mouse(keys)
  return keys:lower():find("mouse", 1, true) ~= nil
end

local function is_key(keys)
  return not keys:lower():find("switch:", 1, true)
end

-- Nova's shortcuts, as Settings lists them: binds of the same id are one,
-- named by the first of them with a description; a bind with no id is fixed
-- (a lid switch, the Copilot key). And the keys of your own config with a
-- description, which only it changes.
local function shortcuts()
  local found, by_id, mine, fixed = list(), {}, {}, {}
  for _, made in ipairs(nova and nova.shortcuts or {}) do
    local id = made.id
    if type(id) ~= "string" then
      if made.handle and made.handle.entry then fixed[made.handle.entry] = true end
      goto next_bind
    end
    local shortcut = by_id[id]
    if not shortcut then
      shortcut = { id = id, section = made.section, records = {} }
      by_id[id] = shortcut
      found[#found + 1] = shortcut
    end
    shortcut.records[#shortcut.records + 1] = made
    if made.handle and made.handle.entry then mine[made.handle.entry] = shortcut end
    if not shortcut.description and type(made.description) == "string" and made.description ~= "" then
      shortcut.description = made.description
      shortcut.named = made
    end
    ::next_bind::
  end

  local listed = list()
  for _, shortcut in ipairs(found) do
    if shortcut.description then
      local first = shortcut.named
      local dragged = type(first.options) == "table" and first.options.mouse == true
      local bound = first.bound
      local state = "default"
      if bound == false then
        state = "off"
      elseif not (first.handle and first.handle.entry and first.handle.entry.live) then
        state = "removed"
      elseif parse(bound).same ~= parse(first.keys).same then
        state = "changed"
      end
      shortcut.state = state
      shortcut.keys = bound or first.keys
      shortcut.dragged = dragged
      listed[#listed + 1] = shortcut
    end
  end

  local yours = list()
  for _, entry in ipairs(binds) do
    if entry.live and not entry.submap and not mine[entry] and not fixed[entry] and is_key(entry.keys)
      and type(entry.description) == "string" and entry.description ~= "" then
      yours[#yours + 1] = entry
    end
  end
  return listed, yours, mine, fixed
end

-- The shortcut <word> names: its id, else the keys it has now, else the keys
-- it comes with.
local function find(listed, word)
  for _, shortcut in ipairs(listed) do
    if shortcut.id == word:lower() then return shortcut end
  end
  local wanted = parse(word).same
  for _, shortcut in ipairs(listed) do
    if (shortcut.state == "default" or shortcut.state == "changed") and parse(shortcut.keys).same == wanted then
      return shortcut
    end
  end
  for _, shortcut in ipairs(listed) do
    if parse(shortcut.named.keys).same == wanted then return shortcut end
  end
end

-- ---- what keys are kept for --------------------------------------------------

local function function_key(word)
  local number = tonumber(word:match("^F(%d+)$") or "")
  return number
end

-- The kernel's console switch, which comes before Hyprland sees the keys.
local console = "Ctrl + Alt + F1 to F12 switch to a text console."

-- Why <keys> cannot be a shortcut of Nova's, or nil. The keys Nova gives a
-- shortcut are its choice, and not asked about.
local function kept_for(parsed)
  local held = {}
  for _, modifier in ipairs(parsed.modifiers) do held[modifier] = true end
  local word = key_word(parsed.keys[1] or "")
  local number = function_key(word)
  if word:match("^XF86SWITCH_VT_") or (held.CTRL and held.ALT and not held.SHIFT and number and number <= 12) then
    return console
  end
  if held.SUPER then return nil end
  -- Keys that type nothing, and no app's: a media key, Print, F13 and up.
  if word:match("^XF86") or word == "PRINT" or word == "PAUSE" or word == "SCROLL_LOCK" or (number or 0) >= 13 then
    return nil
  end
  if held.CTRL and held.ALT and held.SHIFT and number then return nil end
  if not (held.CTRL or held.ALT) then
    if number then return "Apps use F1 to F12 for their own keys. Add Super." end
    return "Keys without Super are for typing. Add Super."
  end
  return "Apps use Ctrl or Alt with a key for their own shortcuts, such as copy and paste. Add Super."
end

-- Why <keys> cannot be <shortcut>'s: kept for something, or another's. The
-- keys it comes with are only asked whether another has them.
local function refused(listed, mine, fixed, shortcut, keys)
  local parsed = parse(keys)
  if parsed.same ~= parse(shortcut.named.keys).same then
    local reason = kept_for(parsed)
    if reason then return reason end
  end
  for _, entry in ipairs(binds) do
    if entry.live and not entry.submap and is_key(entry.keys) and mine[entry] ~= shortcut
      and parse(entry.keys).same == parsed.same then
      local other = mine[entry]
      local what = caps_text(keys)
      if other and other.description then return what .. " is already used for “" .. other.description .. "”." end
      if other or fixed[entry] then return what .. " is already used by Nova." end
      if entry.description then return what .. " is already used for “" .. entry.description .. "” in your config." end
      return what .. " is already used in your config."
    end
  end
  return nil
end

-- ---- the file of changes -------------------------------------------------------

local file = home .. "/.config/nova/hypr/shortcuts.lua"

-- Where a change is written: the file, or what it links to, so that a link
-- (to a dotfiles folder) stays one.
local function target()
  local reader = io.popen("readlink -f -- " .. quote(file) .. " 2>/dev/null")
  local path = reader and reader:read("l")
  if reader then reader:close() end
  return (path and path ~= "") and path or file
end

local function linked()
  return os.execute("test -L " .. quote(file)) == true
end

local function exists(path)
  local there = io.open(path)
  if there then there:close() end
  return there ~= nil
end

-- The changes as the file has them, by id, entries Nova no longer has kept
-- too; nil and why, for a file that is there and cannot be read.
local function read_changes()
  if not exists(file) then return {} end
  local chunk, err = loadfile(file, "t", {})
  local ok, found = false, nil
  if chunk then ok, found = pcall(chunk) end
  if not ok or type(found) ~= "table" then
    return nil, file .. " has a mistake in it (" .. tostring(err or found) .. "). Correct it, or delete it to start again."
  end
  local changes = {}
  for id, to in pairs(found) do
    if type(id) == "string" and (to == false or type(to) == "string") then changes[id] = to end
  end
  return changes
end

-- The file as <changes>, or gone when there are none (emptied, when it is a
-- link). Written whole beside it first, so a reader never finds half.
local function write_changes(changes)
  local ids = {}
  for id in pairs(changes) do ids[#ids + 1] = id end
  table.sort(ids)
  local path = target()
  if #ids == 0 and not linked() then
    local gone, failure = os.remove(path)
    if not gone and exists(path) then return nil, failure end
    return true
  end
  local text = {
    "-- Your changes to Nova's keyboard shortcuts, made in Settings → Keyboard\n",
    "-- Shortcuts (nova shortcuts): each shortcut by its id, as nova shortcuts\n",
    "-- lists them, and the keys it has now, or false for one turned off. Nova\n",
    "-- reads this before it binds its keys. Your own keys go in bindings.lua.\n",
    "return {\n",
  }
  for _, id in ipairs(ids) do
    local to = changes[id]
    text[#text + 1] = "  [" .. string.format("%q", id) .. "] = " .. (to == false and "false" or string.format("%q", to)) .. ",\n"
  end
  text[#text + 1] = "}\n"
  local temporary = path .. ".new"
  local out, err = io.open(temporary, "w")
  if not out then return nil, err end
  local written, failure = out:write(table.concat(text))
  local closed, close_failure = out:close()
  if not written or not closed then
    os.remove(temporary)
    return nil, failure or close_failure
  end
  local moved, move_failure = os.rename(temporary, path)
  if not moved then
    os.remove(temporary)
    return nil, move_failure
  end
  return true
end

-- The change of <shortcut> to <to> (keys, or false), in the file. The entry
-- goes once the shortcut is back as it comes.
local function save(shortcut, to)
  local changes, problem = read_changes()
  if not changes then return nil, problem end
  changes[shortcut.id] = to
  return write_changes(changes)
end

-- ---- what Hyprland has ------------------------------------------------------------

local masks = { { 64, "SUPER" }, { 1, "SHIFT" }, { 4, "CTRL" }, { 8, "ALT" }, { 2, "CAPS" }, { 16, "MOD2" }, { 32, "MOD3" }, { 128, "MOD5" } }

-- The keys of every bind the running Hyprland has (hyprctl binds), as one
-- word each, as parse() makes them; nil where there is no Hyprland to ask.
local function hyprland_keys()
  local reader = io.popen("hyprctl binds -j 2>/dev/null | jq -r '.[] | select((.submap // \"\") == \"\") | \"\\(.modmask)\\t\\(.key)\\t\\(.keycode)\"' 2>/dev/null")
  if not reader then return nil end
  local have, any = {}, false
  for line in reader:lines() do
    local mask, key, code = line:match("^(%d+)\t([^\t]*)\t(%d+)$")
    if mask then
      local held = {}
      for _, bit in ipairs(masks) do
        if (tonumber(mask) // bit[1]) % 2 == 1 then held[#held + 1] = bit[2] end
      end
      if key == "" and tonumber(code) > 0 then key = "code:" .. code end
      if key ~= "" then
        held[#held + 1] = key_word(key)
        have[table.concat(held, " + ")] = true
        any = true
      end
    end
  end
  reader:close()
  return any and have or nil
end

-- ---- the verbs ------------------------------------------------------------------

-- Every error begins with the command's name, as Nova's do; Settings shows
-- what follows it (Util.failureText).
local function fail(message, code)
  io.stderr:write("nova-shortcuts: ", message, "\n")
  os.exit(code or 1)
end

local usage = "Usage: nova-shortcuts [--json | set <id> <keys> | off <id> | reset <id> | reset --all]"

local function as_json(listed, yours, problem)
  local have = hyprland_keys()
  local out = list()
  for _, shortcut in ipairs(listed) do
    local first = shortcut.named
    local on = shortcut.state == "default" or shortcut.state == "changed"
    out[#out + 1] = {
      id = shortcut.id,
      section = shortcut.section,
      description = shortcut.description,
      keys = shortcut.state == "off" and "" or nova.combo(shortcut.keys),
      defaultKeys = nova.combo(first.keys),
      caps = caps(shortcut.state == "off" and first.keys or shortcut.keys, shortcut.dragged),
      defaultCaps = caps(first.keys, shortcut.dragged),
      state = shortcut.state,
      mouse = is_mouse(first.keys),
      -- Whether the running Hyprland has its keys: false where it does not.
      taken = not (have and on and not have[parse(shortcut.keys).same]),
    }
  end
  local own = list()
  for _, entry in ipairs(yours) do
    own[#own + 1] = { description = entry.description, keys = nova and nova.combo(entry.keys) or entry.keys,
      caps = caps(entry.keys, entry.options.mouse == true) }
  end
  -- The first layout's letters by their keycodes, for Settings to name a key
  -- pressed as Hyprland will; none where the keymap could not be read.
  local letters
  for code, symbol in pairs(level1) do
    if symbol:match("^%a$") then
      letters = letters or {}
      letters[tostring(code)] = symbol:upper()
    end
  end
  local _, unreadable = read_changes()
  return json({ shortcuts = out, yours = own, letters = letters, file = file, changes = exists(file),
    problem = problem or unreadable or "" })
end

-- Three columns: the keys, what they do, and the id to name it by.
local function as_text(listed, yours)
  local rows, section = {}, nil
  for _, shortcut in ipairs(listed) do
    if shortcut.section ~= section then
      section = shortcut.section
      rows[#rows + 1] = { heading = section }
    end
    local was = caps_text(shortcut.named.keys, shortcut.dragged)
    if shortcut.state == "off" then
      rows[#rows + 1] = { "off", shortcut.description .. " (was " .. was .. ")", shortcut.id }
    else
      local note = ""
      if shortcut.state == "changed" then note = " (was " .. was .. ")" end
      if shortcut.state == "removed" then note = " (unbound in your config)" end
      rows[#rows + 1] = { caps_text(shortcut.keys, shortcut.dragged), shortcut.description .. note, shortcut.id }
    end
  end
  if #yours > 0 then
    rows[#rows + 1] = { heading = "Your own" }
    for _, entry in ipairs(yours) do
      rows[#rows + 1] = { caps_text(entry.keys, entry.options.mouse == true), entry.description, "" }
    end
  end
  local width = function(text) return utf8.len(text) or #text end
  local wide = { 0, 0 }
  for _, row in ipairs(rows) do
    if not row.heading then
      for column = 1, 2 do wide[column] = math.max(wide[column], width(row[column])) end
    end
  end
  local lines = {}
  for _, row in ipairs(rows) do
    if row.heading then
      lines[#lines + 1] = (#lines > 0 and "\n" or "") .. row.heading
    else
      local line = "  " .. row[1] .. string.rep(" ", wide[1] - width(row[1]) + 2) .. row[2]
      if row[3] ~= "" then line = line .. string.rep(" ", wide[2] - width(row[2]) + 2) .. row[3] end
      lines[#lines + 1] = line
    end
  end
  return table.concat(lines, "\n")
end

-- The keys a modifier is on, which is held with a key and is none.
local modifier_symbols = {
  SHIFT_L = true, SHIFT_R = true, CONTROL_L = true, CONTROL_R = true, ALT_L = true, ALT_R = true,
  SUPER_L = true, SUPER_R = true, META_L = true, META_R = true, HYPER_L = true, HYPER_R = true,
  CAPS_LOCK = true, SHIFT_LOCK = true, NUM_LOCK = true, ISO_LEVEL3_SHIFT = true, ISO_LEVEL5_SHIFT = true,
  MODE_SWITCH = true, ISO_LEVEL3_LOCK = true, ISO_NEXT_GROUP = true,
}

-- Keys as Hyprland matches them: modifiers and one key, that key the first
-- symbol of a key of the first layout, or a keycode (code:<n>); never a
-- modifier, and never a mouse button.
local function valid_keys(keys)
  local parsed = parse(keys)
  if #parsed.keys ~= 1 then return nil, "Keys are modifiers and one key, such as SUPER + SHIFT + B." end
  local key = parsed.keys[1]
  local code = tonumber(key:match("^[Cc][Oo][Dd][Ee]:(%d+)$") or "")
  if code then
    if code < 8 or code > 255 then return nil, "There is no key " .. key .. "." end
  elseif key:upper():match("^XF86SWITCH_VT_") then
    return nil, console
  elseif next(level1_names) then
    local name = same_symbol[key:upper()] or key:upper()
    if not level1_names[name] then
      local on = typed_on[name]
      if on and on ~= "NoSymbol" then
        return nil, key_cap(key) .. " is typed with Shift or AltGr. Name the key it is on: " .. key_cap(on) .. "."
      end
      return nil, "The keyboard has no key " .. key .. "."
    end
    -- As the keymap spells it, a letter as Nova writes them, a capital.
    key = level1_names[name]
    if #key == 1 then key = key:upper() end
  elseif not key:match("^[%w_]+$") then
    return nil, "There is no key " .. key .. "."
  end
  if modifier_symbols[key_word(key)] then
    return nil, "A modifier is held with a key, and is none itself."
  end
  if key:match("^%a$") then key = key:upper() end
  local modifiers = table.concat(parsed.modifiers, " + ")
  return parse(modifiers == "" and key or modifiers .. " + " .. key)
end

local verb = arg[1] or ""
if verb == "-h" or verb == "--help" then
  print(usage)
  os.exit(0)
end
local known_verbs = { [""] = true, ["--json"] = true, set = true, off = true, reset = true }
if not known_verbs[verb] then
  io.stderr:write(usage, "\n")
  os.exit(2)
end

-- Every shortcut back as it comes, whatever the config does: the way out
-- from a text console, where a config with a mistake leaves Hyprland.
if verb == "reset" and arg[2] == "--all" then
  local ok, err = write_changes({})
  if not ok then fail("Could not write " .. target() .. ": " .. tostring(err)) end
  os.exit(0)
end

local problem = run_config()
read_keymap()
local listed, yours, mine, fixed = shortcuts()

if verb == "" then
  local _, unreadable = read_changes()
  if problem then io.stderr:write("nova-shortcuts: ", problem, "\n") end
  if unreadable then io.stderr:write("nova-shortcuts: ", unreadable, "\n") end
  print(as_text(listed, yours))
  os.exit(#listed > 0 and 0 or 1)
end

if verb == "--json" then
  print(as_json(listed, yours, problem))
  os.exit(0)
end

if not nova then fail("Nova's shortcuts are not in your Hyprland config.") end

local word = arg[2]
if not word or word == "" then
  io.stderr:write(usage, "\n")
  os.exit(2)
end
local shortcut = find(listed, word)
if not shortcut then fail("Nova has no shortcut " .. word .. ".") end
local default = shortcut.named.keys

local to
if verb == "off" then
  to = false
elseif verb == "reset" then
  to = nil
  if shortcut.state == "default" then os.exit(0) end
  local why = refused(listed, mine, fixed, shortcut, default)
  if why then fail(why) end
elseif verb == "set" then
  local keys = arg[3]
  if not keys or keys == "" then
    io.stderr:write(usage, "\n")
    os.exit(2)
  end
  if is_mouse(default) then fail("“" .. shortcut.description .. "” is done with the mouse: it can be turned off, not given keys.") end
  local parsed, why = valid_keys(keys)
  if not parsed then fail(why) end
  why = refused(listed, mine, fixed, shortcut, parsed.combo)
  if why then fail(why) end
  -- Back on the keys it comes with is no change at all.
  if parsed.same ~= parse(default).same then to = parsed.combo end
end

local ok, err = save(shortcut, to)
if not ok then fail(tostring(err)) end
