-- Keys pressed right after one that opens a window of the shell's that takes
-- them: the menu, the clipboard, the emojis, a panel of the bar. That window has
-- the keyboard once it is on screen, and until then a key would go to the app
-- below. So they are kept here from the key on, and pressed again in the window
-- when the shell says it has the keyboard (SearchHeader.qml, ImagePicker.qml,
-- PanelSurface.qml).

local SUBMAP = "nova:typing"
-- The longest they are kept, in ms, should the window not come.
local LONGEST = 1000

hl.define_submap(SUBMAP, function()
  hl.bind("catchall", function() end, { ignore_mods = true })
end)
-- Read again while keys were kept, this file no longer knows of them.
if hl.get_current_submap() == SUBMAP then hl.dispatch(hl.dsp.submap("reset")) end

local kept

local function on_screen(namespace)
  for _, layer in ipairs(hl.get_layers({ namespace = namespace })) do
    if layer.mapped then return true end
  end
  return false
end

local function held(modifier)
  return hl.is_key_down(modifier .. "_L") or hl.is_key_down(modifier .. "_R")
end

local function send(mods, key, state, window)
  hl.dispatch(hl.dsp.send_key_state({ mods = table.concat(mods, " "), key = key, state = state, window = window }))
end

-- Keeps no more keys. Those there are go to the window they are for, which has
-- the keyboard now; where it did not come, they are dropped.
local function let_go()
  local these = kept
  kept = nil
  these.listener:remove()
  hl.dispatch(hl.dsp.submap(these.submap == "" and "reset" or these.submap))
  if #these == 0 or not on_screen(these.namespace) then return end

  local caps, num
  for _, device in ipairs(hl.get_devices()) do
    if device.type == "keyboard" and device.main then caps, num = device.caps_lock, device.num_lock end
  end
  for _, press in ipairs(these) do
    if caps then press.mods[#press.mods + 1] = "CAPS" end
    if num then press.mods[#press.mods + 1] = "MOD2" end
    send(press.mods, press.key, "down")
    send(press.mods, press.key, "up")
  end

  -- A key sent leaves the field with no lock, layout or modifier, until the
  -- next of them is pressed; the keyboard coming back to it brings them. So
  -- let go of a key there is not in a window, which has the keyboard for that
  -- long. Not an X11 one: Hyprland can leave it there.
  for _, window in ipairs(hl.get_windows({ mapped = true })) do
    if not window.xwayland then return send({}, "code:8", "up", window) end
  end
end

-- Keeps the keys from now on for the field in the layer <namespace>; not where
-- that is open and has them, nor without a shell to open it.
function nova.keep_keys(namespace)
  if kept or on_screen(namespace) or not on_screen("nova-background") then return end
  local these = { namespace = namespace, submap = hl.get_current_submap() }
  these.listener = hl.on("input.keyboard.key", function(code, _, state)
    -- With Super it is a shortcut, not something typed.
    if state ~= 1 or held("Super") then return end
    local mods = {}
    if held("Shift") then mods[#mods + 1] = "SHIFT" end
    if held("Control") then mods[#mods + 1] = "CTRL" end
    if held("Alt") then mods[#mods + 1] = "ALT" end
    if hl.is_key_down("ISO_Level3_Shift") then mods[#mods + 1] = "MOD5" end
    these[#these + 1] = { key = "code:" .. code, mods = mods }
  end)
  hl.timer(function()
    if kept == these then let_go() end
  end, { timeout = LONGEST, type = "oneshot" })
  kept = these
  hl.dispatch(hl.dsp.submap(SUBMAP))
end

-- For the shell, once the field has the keyboard.
function nova.give_keys()
  if kept and on_screen(kept.namespace) then let_go() end
end

-- For the shell, where the key opened no such window (ShellKeys.qml).
function nova.drop_keys()
  if kept then let_go() end
end
