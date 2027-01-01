-- Keyboard, mouse and touchpad. Only what differs from Hyprland's defaults.
-- https://wiki.hypr.land/Configuring/Basics/Variables/#input

local keyboard = require("default.hypr.keyboard").layout()

hl.config({
  input = {
    kb_layout = keyboard.layout,
    kb_variant = keyboard.variant,
    -- No key is remapped: Caps Lock is Caps Lock.
    kb_options = keyboard.options,
    -- A held key repeats sooner and faster.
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

  misc = {
    key_press_enables_dpms = true,
    mouse_move_enables_dpms = true,
  },

  gestures = {
    -- A swipe ends at the display's first and last workspace.
    workspace_swipe_create_new = false,
    -- A third of the way is enough, and a quick flick always.
    workspace_swipe_cancel_ratio = 0.3,
    workspace_swipe_min_speed_to_force = 20,
  },
})

-- Three fingers sideways move to the workspace beside, which follows them.
hl.gesture({ fingers = 3, direction = "horizontal", action = "workspace" })

-- Terminals each take a touchpad scroll their own way.
nova.window("(Alacritty|kitty|foot)", { scroll_touchpad = 1.5 })
nova.window("com.mitchellh.ghostty", { scroll_touchpad = 0.2 })
