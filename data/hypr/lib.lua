-- The global `nova`: what Nova's Hyprland settings are written with, and yours
-- in ~/.config/nova/hypr can be.
--
--   nova.bind(keys, description, action [, options])
--   nova.section(name)              the shortcuts' section in Settings, for the binds after it
--   nova.window(match, rules)
--   nova.launch(command)            the command as an app of its own
--   nova.launch_on_start(command)   that, once the session has started
--   nova.exec_on_start(command)     the command as is, once the session has started
--   nova.actions                    Lua functions the keys run, by name

local function setting(name, default)
  local value = os.getenv(name) or ""
  return value ~= "" and value or default
end

local home = os.getenv("HOME")

nova = {
  home = home,
  path = setting("NOVA_PATH", "/usr/share/nova"),
  state = setting("XDG_STATE_HOME", home .. "/.local/state") .. "/nova",
  -- SUPER + K runs one as `hyprctl dispatch nova.actions.<name>`.
  actions = {},
}

-- A value as one shell word.
function nova.quote(value)
  return "'" .. tostring(value):gsub("'", "'\\''") .. "'"
end

function nova.launch(command)
  return "nova-launch -- " .. command
end

-- Whether a connector is the laptop's own panel.
function nova.internal(name)
  name = name or ""
  return (name:match("^eDP%-") or name:match("^LVDS%-") or name:match("^DSI%-")) ~= nil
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

-- Nova's shortcuts: the keys bound while a section is named, as Settings →
-- Keyboard Shortcuts lists them. Each is known by its id (options.id), which
-- stays the same whatever keys it is on; binds of one id (a press and its
-- release) are one shortcut, and one with no id (a lid switch) is fixed. In
-- order: { id, section, description, keys (as it comes), bound (the keys it
-- has, false when turned off), options, handle }.
nova.shortcuts = {}

local section
function nova.section(name)
  section = name
end

-- The modifiers by every name Hyprland takes for them, and the order they
-- are written in.
local modifiers = {
  SUPER = "SUPER", WIN = "SUPER", LOGO = "SUPER", MOD4 = "SUPER", META = "SUPER",
  SHIFT = "SHIFT", CTRL = "CTRL", CONTROL = "CTRL", ALT = "ALT", MOD1 = "ALT",
  CAPS = "CAPS", MOD2 = "MOD2", MOD3 = "MOD3", MOD5 = "MOD5",
}
local order = { "SUPER", "SHIFT", "CTRL", "ALT", "CAPS", "MOD2", "MOD3", "MOD5" }

-- Keys in one form: "super+shift + b" is "SUPER + SHIFT + b".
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
  table.move(words, 1, #words, #combo + 1, combo)
  return table.concat(combo, " + ")
end

-- Your changes to Nova's shortcuts, which Settings writes (nova shortcuts): a
-- table from a shortcut's id to the keys it has now, or to false. Read as
-- data, with no globals; a file that cannot be read changes nothing.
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
-- The description is what SUPER + K and Settings list. Where the action opens a
-- window of the shell's that hears keys, options.field is its layer's namespace:
-- what is typed next goes there (typing.lua). Returns the bind's handle: nil
-- for a shortcut of Nova's that you turned off.
function nova.bind(keys, description, action, options)
  local opts = {}
  for key, value in pairs(options or {}) do opts[key] = value end
  opts.description = description
  -- The id and the field are Nova's, not Hyprland's.
  local id, field = opts.id, opts.field
  opts.id, opts.field = nil, nil
  if field then nova.bind(keys, nil, function() nova.keep_keys(field) end, { id = id }) end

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

-- Binds that are there only while a layer of `namespace` is on screen: make()
-- makes them and returns their handles. They go by handle, as unbinding their
-- keys would take your own binds of the same keys too. Hyprland is asked which
-- layers are left: a count would be wrong for good after one missed close.
function nova.bind_while_layer(namespace, make)
  local handles
  hl.on("layer.opened", function(layer)
    if layer.namespace ~= namespace or handles then return end
    handles = make()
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
  local rule = { match = type(match) == "string" and { class = match } or match }
  for key, value in pairs(rules) do rule[key] = value end
  return hl.window_rule(rule)
end

function nova.exec_on_start(command)
  hl.on("hyprland.start", function() hl.exec_cmd(command) end)
end

function nova.launch_on_start(command)
  nova.exec_on_start(nova.launch(command))
end
