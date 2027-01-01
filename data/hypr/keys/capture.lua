-- Screenshots, screen recording, the colour picker and text from the screen.

nova.section("Screenshots and recording")

-- PRINT is the shell's: the screen freezes as the key goes down. While there
-- is no shell (it is restarting), the command takes the screen in use.
local function screenshot()
  for _, layer in ipairs(hl.get_layers({ namespace = "nova-background" })) do
    if layer.mapped then return hl.dispatch(hl.dsp.global("nova:screenshot")) end
  end
  hl.dispatch(hl.dsp.exec_cmd("nova-capture-screenshot"))
end
nova.bind("PRINT", "Screenshot", screenshot, { id = "screenshot" })
-- Scissors, or Fn and PRINT on a ThinkPad.
nova.bind("XF86SelectiveScreenshot", "Screenshot", screenshot, { id = "screenshot-key" })
nova.bind("SHIFT + PRINT", "Mark up the last screenshot", hl.dsp.global("nova:screenshot-markup"), { id = "screenshot-markup" })
nova.bind("ALT + PRINT", "Start or stop screen recording", "nova-capture-screenrecording", { id = "screen-recording" })
nova.bind("SUPER + PRINT", "Pick a color", "nova-session-pgrep --signal TERM -x hyprpicker || hyprpicker -a", { id = "pick-color" })
nova.bind("SUPER + CTRL + PRINT", "Copy text from the screen", "nova-capture-text", { id = "copy-text-from-screen" })
nova.bind("SUPER + CTRL + C", "Capture menu", "nova-menu toggle capture", { id = "capture-menu", field = "nova-menu" })
