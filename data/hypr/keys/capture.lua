-- Screenshots, screen recording, the colour picker and text from the screen.

nova.section("Screenshots and Recording")

-- PRINT is the shell's (its screen picker): the screen freezes as the key
-- goes down, and no process starts before it. Without the shell (none of its
-- backgrounds on screen: it is restarting, or it was stopped), the command
-- picks with slurp.
nova.bind("PRINT", "Screenshot", function()
  for _, layer in ipairs(hl.get_layers({ namespace = "nova-background" })) do
    if layer.mapped then return hl.dispatch(hl.dsp.global("nova:screenshot")) end
  end
  hl.dispatch(hl.dsp.exec_cmd("nova-capture-screenshot"))
end, { id = "screenshot" })
nova.bind("ALT + PRINT", "Start or stop screen recording", "nova-capture-screenrecording --stop-recording || nova-menu toggle capture.screenrecord", { id = "screen-recording" })
nova.bind("SUPER + PRINT", "Pick a color", "nova-session-pgrep --signal TERM -x hyprpicker || hyprpicker -a", { id = "pick-color" })
nova.bind("SUPER + CTRL + PRINT", "Copy text from the screen", "nova-capture-text", { id = "copy-text-from-screen" })
nova.bind("SUPER + CTRL + C", "Capture menu", "nova-menu toggle capture", { id = "capture-menu" })

-- While slurp's region picker (one layer per display, where the shell's is
-- not there to pick) is up, the keyboard picks too: RETURN takes the
-- highlighted window, CTRL + RETURN the whole screen, and TAB and the arrows
-- move between windows (nova-capture-region). The shell's takes its keys
-- itself. Made as the picker opens, they are no shortcuts of their own.
nova.bind_while_layer("selection", function()
  local function pick(keys, description, mode)
    return nova.bind(keys, description, "nova-capture-region " .. mode)
  end
  local handles = {
    pick("RETURN", "Capture highlighted window", "--take-window"),
    pick("CTRL + RETURN", "Capture entire screen", "--take-fullscreen"),
    pick("TAB", "Select next window to capture", "--select-window next"),
    pick("CTRL + TAB", "Select previous window to capture", "--select-window prev"),
  }
  for _, direction in ipairs({ "left", "right", "up", "down" }) do
    handles[#handles + 1] = pick(direction:upper(), "Select window to capture", "--select-window " .. direction)
  end
  return handles
end)
