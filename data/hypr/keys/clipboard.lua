-- SUPER + C, V and X copy, paste and cut in any window, a terminal too, and in
-- the shell's panels.

nova.section("System")

-- Presses mods + key in what has the focus, and lets go 50 ms later:
-- Hyprland's send_shortcut can leave the key held and repeating
-- (https://github.com/hyprwm/Hyprland/discussions/14099).
local function tap(mods, key)
  local function key_goes(state)
    hl.dispatch(hl.dsp.send_key_state({ mods = mods, key = key, state = state }))
  end
  key_goes("down")
  hl.timer(function() key_goes("up") end, { timeout = 50, type = "oneshot" })
end

-- Whether a layer, not a window, has the keys: a launcher's holds them all (1),
-- and a panel of the shell's lets a click elsewhere have them back.
local function in_layer()
  for _, layer in ipairs(hl.get_layers()) do
    local takes = layer.keyboard_interactivity
    if layer.mapped and (takes == 1 or takes == 2 and layer.namespace:match("^nova%-")) then return true end
  end
  return false
end

-- Terminals carry the terminal tag (rules.lua); Hyprland reports a tag a rule
-- set with a trailing "*". The active window stays so under a layer.
local function in_terminal()
  local window = not in_layer() and hl.get_active_window()
  for _, tag in ipairs(window and window.tags or {}) do
    if tag == "terminal" or tag == "terminal*" then return true end
  end
  return false
end

-- A terminal takes Ctrl + C as an interrupt. With Shift they copy and paste in
-- every terminal; Shift + Insert would paste what was selected last in Kitty,
-- Alacritty, Ghostty and Foot.
nova.bind("SUPER + C", "Copy", function()
  if in_terminal() then tap("CTRL SHIFT", "C") else tap("CTRL", "C") end
end, { id = "copy" })
nova.bind("SUPER + V", "Paste", function()
  if in_terminal() then tap("CTRL SHIFT", "V") else tap("CTRL", "V") end
end, { id = "paste" })
nova.bind("SUPER + X", "Cut", function() tap("CTRL", "X") end, { id = "cut" })
nova.bind("SUPER + CTRL + V", "Clipboard history", "nova-shell shell toggle nova.clipboard", { id = "clipboard-history", field = "nova-clipboard" })
