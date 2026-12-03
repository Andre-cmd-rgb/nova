-- SUPER + C, V and X copy, paste and cut in any window, a terminal too, and in
-- the shell's panels.

nova.section("System")

-- Presses mods + key in what has the focus, a window or a layer (a panel), and
-- lets go 50 ms later. Hyprland's send_shortcut can leave the key it sends held
-- and repeating (https://github.com/hyprwm/Hyprland/discussions/14099), so the
-- press and the release go separately. A virtual keyboard (wtype) would not
-- do: the SUPER still held down would join the shortcut.
local function tap(mods, key)
  local function key_goes(state)
    hl.dispatch(hl.dsp.send_key_state({ mods = mods, key = key, state = state }))
  end
  key_goes("down")
  hl.timer(function() key_goes("up") end, { timeout = 50, type = "oneshot" })
end

-- Terminals carry the terminal tag (rules.lua); Hyprland reports a tag a rule
-- set with a trailing "*".
local function in_terminal()
  local window = hl.get_active_window()
  for _, tag in ipairs(window and window.tags or {}) do
    if tag == "terminal" or tag == "terminal*" then return true end
  end
  return false
end

-- A terminal takes Ctrl + C as an interrupt, so it gets the Insert shortcuts.
nova.bind("SUPER + C", "Copy", function()
  if in_terminal() then tap("CTRL", "Insert") else tap("CTRL", "C") end
end, { id = "copy" })
nova.bind("SUPER + V", "Paste", function()
  if in_terminal() then tap("SHIFT", "Insert") else tap("CTRL", "V") end
end, { id = "paste" })
nova.bind("SUPER + X", "Cut", function() tap("CTRL", "X") end, { id = "cut" })
nova.bind("SUPER + CTRL + V", "Clipboard history", "nova-shell shell toggle nova.clipboard", { id = "clipboard-history" })
