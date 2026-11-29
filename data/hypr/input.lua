-- Keyboard, mouse and touchpad.
-- https://wiki.hypr.land/Configuring/Basics/Variables/#input

local keyboard = require("default.hypr.keyboard").layout()

-- Focus follows the mouse, at the pointer's own speed, as Hyprland has them.
hl.config({
  input = {
    kb_layout = keyboard.layout,
    kb_variant = keyboard.variant,
    -- Nova remaps no key: Caps Lock is Caps Lock.
    kb_options = keyboard.options,
    -- A held key repeats sooner, and faster, than Hyprland's 600 ms and 25 a second.
    repeat_rate = 40,
    repeat_delay = 250,
    numlock_by_default = true,
    touchpad = {
      -- Content follows the fingers.
      natural_scroll = true,
      -- One finger clicks left, two right and three middle, anywhere on the pad.
      clickfinger_behavior = true,
      scroll_factor = 0.4,
    },
  },

  -- A key press or a mouse move turns the displays back on once they are off.
  misc = {
    key_press_enables_dpms = true,
    mouse_move_enables_dpms = true,
  },

  -- The swipe below stops at the display's first and last workspace, as a Mac
  -- does at its first and last space, rather than making a new one past the
  -- last.
  gestures = { workspace_swipe_create_new = false },
})

-- Four fingers sideways move to the workspace beside, which follows the
-- fingers: they go left for the next one, as on a Mac, however the touchpad
-- scrolls. The swipe goes through the workspaces of the display the pointer
-- is on that have windows, in their numbers' order, as Super+Tab goes
-- through them. Three fingers are left to the apps.
hl.gesture({ fingers = 4, direction = "horizontal", action = "workspace" })

-- Terminals each take a touchpad scroll their own way: faster in these three,
-- slower in Ghostty.
nova.window("(Alacritty|kitty|foot)", { scroll_touchpad = 1.5 })
nova.window("com.mitchellh.ghostty", { scroll_touchpad = 0.2 })
