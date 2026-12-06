-- Volume, brightness, the keyboard light, the touchpad and media keys. Every
-- one of them works on the lock screen too.

nova.section("System")

local function key(id, keys, description, action)
  nova.bind(keys, description, action, { id = id, locked = true })
end

-- Volume, brightness, the keyboard light and the media player are the
-- shell's global shortcuts (volume to the keyboard light its nova.keys
-- service, the player src/shell/services/ShellKeys.qml): a press starts no
-- process, or one lookup behind a speaker tuning, and a backlight step one
-- brightnessctl. A global shortcut gets a press and a release and nothing
-- between, so the shell repeats a held key itself.
local function shell(name)
  return hl.dsp.global("nova:" .. name)
end

key("volume-up", "XF86AudioRaiseVolume", "Volume up", shell("volume-up"))
key("volume-down", "XF86AudioLowerVolume", "Volume down", shell("volume-down"))
key("mute", "XF86AudioMute", "Mute", shell("volume-mute"))
key("mute-microphone", "XF86AudioMicMute", "Mute the microphone", "nova-audio-input-mute")
key("brightness-up", "XF86MonBrightnessUp", "Brightness up", shell("brightness-up"))
key("brightness-down", "XF86MonBrightnessDown", "Brightness down", shell("brightness-down"))
key("brightness-full", "SHIFT + XF86MonBrightnessUp", "Full brightness", shell("brightness-max"))
key("brightness-lowest", "SHIFT + XF86MonBrightnessDown", "Lowest brightness", shell("brightness-min"))
key("keyboard-light-up", "XF86KbdBrightnessUp", "Keyboard light brighter", shell("keyboard-up"))
key("keyboard-light-down", "XF86KbdBrightnessDown", "Keyboard light dimmer", shell("keyboard-down"))
key("keyboard-light-level", "XF86KbdLightOnOff", "Keyboard light level", shell("keyboard-cycle"))
key("touchpad", "XF86TouchpadToggle", "Touchpad on or off", "nova-toggle-touchpad")
key("touchpad-on", "XF86TouchpadOn", "Touchpad on", "nova-toggle-touchpad on")
key("touchpad-off", "XF86TouchpadOff", "Touchpad off", "nova-toggle-touchpad off")

-- With ALT, in finer steps.
key("volume-up-a-little", "ALT + XF86AudioRaiseVolume", "Volume up a little", shell("volume-up-fine"))
key("volume-down-a-little", "ALT + XF86AudioLowerVolume", "Volume down a little", shell("volume-down-fine"))
key("brightness-up-a-little", "ALT + XF86MonBrightnessUp", "Brightness up a little", shell("brightness-up-fine"))
key("brightness-down-a-little", "ALT + XF86MonBrightnessDown", "Brightness down a little", shell("brightness-down-fine"))

-- The player the shell shows (its media service).
key("next-track", "XF86AudioNext", "Next track", shell("media-next"))
key("next-track-play-key", "ALT + XF86AudioPlay", "Next track", shell("media-next"))
key("play-pause-pause-key", "XF86AudioPause", "Play or pause", shell("media-play-pause"))
key("play-pause", "XF86AudioPlay", "Play or pause", shell("media-play-pause"))
key("previous-track", "XF86AudioPrev", "Previous track", shell("media-previous"))
key("previous-track-play-key", "ALT + SHIFT + XF86AudioPlay", "Previous track", shell("media-previous"))
key("eject", "XF86Eject", "Eject", "eject")

key("next-sound-output", "SHIFT + XF86AudioMute", "Next sound output", "nova-audio-output-switch")
key("next-media-player-pause-key", "SHIFT + XF86AudioPause", "Next media player", shell("media-next-player"))
key("next-media-player", "SHIFT + XF86AudioPlay", "Next media player", shell("media-next-player"))
