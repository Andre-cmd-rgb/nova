-- The global `nova`: Nova's helpers for its Hyprland config, and for yours in
-- ~/.config/hypr. `o` is the same table, under the name older configs use.
--
--   nova.bind(keys, description, action [, options])
--   nova.section(name)              the shortcuts' section in Settings, for the binds after it
--                                   (each of Nova's shortcuts has options.id, its name)
--   nova.window(match, rules)
--   nova.launch(command)            the command as an app of its own
--   nova.launch_on_start(command)   that, once the session has started
--   nova.exec_on_start(command)     the command as is, once the session has started
--   nova.actions                    Lua functions Nova's keys run, by name

local function setting(name, default)
  local value = os.getenv(name)
  if value == nil or value == "" then return default end
  return value
end

local home = os.getenv("HOME")

nova = {
  home = home,
  path = setting("NOVA_PATH", "/usr/share/nova"),
  lib = setting("NOVA_LIB", "/usr/lib/nova"),
  -- Where Nova's tools keep the user's state.
  state = setting("XDG_STATE_HOME", home .. "/.local/state") .. "/nova",
}
o = nova

-- The Lua functions Nova's keys run (keys/windows.lua), by name: SUPER + K
-- runs one as Hyprland's `hyprctl dispatch nova.actions.<name>`, which takes
-- a function as it takes a dispatcher.
nova.actions = {}

-- A value as one shell word.
function nova.quote(value)
  return "'" .. tostring(value):gsub("'", "'\\''") .. "'"
end

function nova.launch(command)
  return "nova-launch -- " .. command
end

-- What a key runs, from one of the shorthands nova.bind takes.
local function command(action)
  if type(action) ~= "table" then return action end
  if action.nova then return "nova-launch-" .. action.nova end
  if action.launch then
    if action.focus then
      return "nova-launch-or-focus " .. nova.quote(action.focus) .. " " .. nova.quote(nova.launch(action.launch))
    end
    return nova.launch(action.launch)
  end
  if action.tui then
    return (action.focus and "nova-launch-or-focus-tui " or "nova-launch-tui ") .. nova.quote(action.tui)
  end
  return action
end

-- Nova's keyboard shortcuts: the keys bound while a section is named, which
-- Settings → Keyboard Shortcuts lists under that name, as `nova shortcuts`
-- does. Each is known by its id (options.id, "close-window"), which stays
-- the same whatever keys it comes with, and binds with the same id (a press
-- and its release) are one shortcut, named by the one with a description. A
-- bind in a section with no id (a lid switch) is fixed. What was bound is
-- kept in nova.shortcuts, in order: { id, section, description, keys (as it
-- comes), bound (the keys it has now, or false for one turned off), options,
-- handle }.
nova.shortcuts = {}

local section
-- The section the binds after this are in; nil for binds that are no
-- shortcut of Nova's (yours, and those Nova makes as a layer opens).
function nova.section(name)
  section = name
end

-- The modifiers by every name Hyprland takes for them, and in the order
-- they are written.
local modifiers = {
  SUPER = "SUPER", WIN = "SUPER", LOGO = "SUPER", MOD4 = "SUPER", META = "SUPER",
  SHIFT = "SHIFT", CTRL = "CTRL", CONTROL = "CTRL", ALT = "ALT", MOD1 = "ALT",
  CAPS = "CAPS", MOD2 = "MOD2", MOD3 = "MOD3", MOD5 = "MOD5",
}
local order = { "SUPER", "SHIFT", "CTRL", "ALT", "CAPS", "MOD2", "MOD3", "MOD5" }

-- Keys in one form: "super+shift + b" is "SUPER + SHIFT + b", the
-- modifiers in one order and spelling and the keys as written.
function nova.combo(keys)
  local held, words = {}, {}
  for word in tostring(keys):gmatch("[^+]+") do
    local part = word:match("^%s*(.-)%s*$")
    if modifiers[part:upper()] then
      held[modifiers[part:upper()]] = true
    elseif part ~= "" then
      words[#words + 1] = part
    end
  end
  local combo = {}
  for _, modifier in ipairs(order) do
    if held[modifier] then combo[#combo + 1] = modifier end
  end
  for _, word in ipairs(words) do combo[#combo + 1] = word end
  return table.concat(combo, " + ")
end

-- Your changes to Nova's shortcuts, which Settings writes (nova shortcuts):
-- a table from a shortcut's id to the keys it has now, or to false. Read
-- with no globals (only strings' own methods are there to call); a file that
-- cannot be read changes nothing, so a mistake in it leaves Nova's keys as
-- they come.
nova.shortcuts_file = home .. "/.config/nova/hypr/shortcuts.lua"
local changes = {}

function nova.read_shortcut_changes(path)
  changes = {}
  local chunk = loadfile(path or nova.shortcuts_file, "t", {})
  local read, found = false, nil
  if chunk then read, found = pcall(chunk) end
  if not read or type(found) ~= "table" then return end
  for id, to in pairs(found) do
    if type(id) == "string" and (to == false or (type(to) == "string" and to:match("%S"))) then
      changes[id] = to
    end
  end
end

-- Binds keys ("SUPER + SHIFT + B") to an action: a dispatcher (hl.dsp.*), a
-- Lua function, a shell command, or a shorthand:
--   { nova = "browser" }               nova-launch-browser
--   { launch = "app" }                 app, as an app of its own
--   { launch = "app", focus = "re" }   the window whose class matches re, else app
--   { tui = "btop" [, focus = true] }  btop in a terminal [or its window, if open]
-- The description is what SUPER + K and Settings list. Returns the bind's
-- handle: nil for a shortcut of Nova's that you turned off.
function nova.bind(keys, description, action, options)
  local opts = {}
  for key, value in pairs(options or {}) do opts[key] = value end
  opts.description = description
  -- The id is Nova's, not Hyprland's.
  local id = opts.id
  opts.id = nil

  local dispatcher = command(action)
  if type(dispatcher) == "string" then dispatcher = hl.dsp.exec_cmd(dispatcher) end
  if not section then return hl.bind(keys, dispatcher, opts) end

  local shortcut = { id = id, section = section, description = description, keys = keys, bound = keys, options = options }
  nova.shortcuts[#nova.shortcuts + 1] = shortcut
  local changed = id and changes[id]
  if changed == false then
    shortcut.bound = false
    return nil
  end
  -- Keys Hyprland does not take leave the shortcut on its own.
  if changed then
    local made, handle = pcall(hl.bind, changed, dispatcher, opts)
    if made and handle then
      shortcut.bound, shortcut.handle = changed, handle
      return handle
    end
  end
  shortcut.handle = hl.bind(keys, dispatcher, opts)
  return shortcut.handle
end

-- A key that turns one of Nova's toggles (nova-toggle-<name>) on or off.
function nova.bind_toggle(keys, description, toggle, options)
  return nova.bind(keys, description, "nova-toggle-" .. toggle, options)
end

-- Binds that exist only while a layer of `namespace` is on screen: made by
-- make(), which returns their handles, as the first opens, and removed by
-- handle once none is left (unbinding the key would take a binding of the
-- same key in your config with it). Hyprland is asked which are left, rather
-- than told by a count, so one close that goes unseen is put right at the next.
-- They are no shortcuts of Nova's: they are made outside any section.
function nova.bind_while_layer(namespace, make)
  local handles
  hl.on("layer.opened", function(layer)
    if layer.namespace ~= namespace or handles then return end
    local was = section
    section = nil
    handles = make()
    section = was
  end)
  hl.on("layer.closed", function(layer)
    if layer.namespace ~= namespace or not handles then return end
    for _, other in ipairs(hl.get_layers({ namespace = namespace })) do
      if other.address ~= layer.address and other.mapped then return end
    end
    for _, handle in ipairs(handles) do handle:unbind() end
    handles = nil
  end)
end

-- A window rule. `match` is a class pattern, or a table of what to match
-- ({ class = ..., title = ..., tag = ... }).
function nova.window(match, rules)
  local rule = {}
  for key, value in pairs(rules) do rule[key] = value end
  if type(match) == "string" then
    rule.match = { class = match }
  else
    rule.match = {}
    for key, value in pairs(match) do rule.match[key] = value end
  end
  return hl.window_rule(rule)
end

function nova.exec_on_start(command)
  hl.on("hyprland.start", function() hl.exec_cmd(command) end)
end

function nova.launch_on_start(command)
  nova.exec_on_start(nova.launch(command))
end

-- Runs a Lua file when it exists. Errors inside it surface as usual.
function nova.run_if_present(path)
  local file = io.open(path)
  if not file then return end
  file:close()
  dofile(path)
end

-- The *.lua files in each directory, sorted, from one process: Lua cannot list
-- a directory itself. Returns { [directory] = { path, ... } }.
function nova.lua_files(directories)
  local found = {}
  local words = {}
  for _, directory in ipairs(directories) do
    found[directory] = {}
    words[#words + 1] = nova.quote(directory)
  end

  local find = io.popen("exec find " .. table.concat(words, " ") .. " -maxdepth 1 -type f -name '*.lua' 2>/dev/null")
  if find then
    for path in find:lines() do
      local list = found[path:match("^(.*)/[^/]*$")]
      if list then list[#list + 1] = path end
    end
    find:close()
  end

  for _, list in pairs(found) do table.sort(list) end
  return found
end
