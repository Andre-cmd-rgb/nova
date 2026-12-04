// The volume and brightness keys' arithmetic, as nova-audio-output-volume,
// nova-brightness-display and nova-brightness-keyboard have it.

// The microphone-mute light for the default microphone's <audio> (PipeWire's,
// none while there is no microphone): "on" while it is muted, "off" while it
// is not, as nova-brightness-keyboard-mute takes them, and "" with none,
// which leaves the light as it is.
function micLight(audio) {
  if (!audio) return ""
  return audio.muted ? "on" : "off"
}

// The volume <volume> (PipeWire's, 1.0 at 100%) moves to by <delta> percent.
// Up stops at 100 even from above it; down only at 0.
function volumeStep(volume, delta) {
  var next = Math.round(Number(volume || 0) * 100) + delta
  if (delta > 0) next = Math.min(next, 100)
  return Math.max(0, next)
}

// Whether the sink <name> may stand in front of another, where its loudness
// lives (a speaker tuning, EasyEffects): only an ALSA output is surely its
// own, as nova-audio-output-sink has it, and nothing is no sink at all.
function sinkFronts(name) {
  name = String(name || "")
  return name !== "" && name.indexOf("alsa_output.") !== 0
}

// Whether a held volume key has further to go from <percent>.
function volumeMore(percent, delta) {
  return delta > 0 ? percent < 100 : percent > 0
}

// The OSD's icon for the volume: the speaker struck through when muted or
// silent.
function volumeIcon(percent, muted) {
  return muted || percent === 0 ? "volume-muted" : "volume-high"
}

// The brightness a key moves to from <current>: by 1 at or below 5% and by 5
// above it, by 1 with Alt, all the way with Shift. Never below 1%, where a
// panel is as dim as it goes and still lit.
function brightnessStep(current, key) {
  switch (key) {
    case "up": return Math.min(100, current + (current < 5 ? 1 : 5))
    case "down": return Math.max(1, current - (current <= 5 ? 1 : 5))
    case "up-fine": return Math.min(100, current + 1)
    case "down-fine": return Math.max(1, current - 1)
    case "max": return 100
    case "min": return 1
  }
  return current
}

// Whether a held brightness key has further to go from <percent>: Shift's
// all-the-way is one press.
function brightnessMore(percent, key) {
  if (key === "up" || key === "up-fine") return percent < 100
  if (key === "down" || key === "down-fine") return percent > 1
  return false
}

// The percent a backlight's raw <value> out of <max> is, or -1 unread.
function backlightPercent(value, max) {
  value = parseInt(value, 10)
  max = parseInt(max, 10)
  if (isNaN(value) || isNaN(max) || max <= 0) return -1
  return Math.round(value * 100 / max)
}

// Whether <name> is a laptop's own panel (eDP, LVDS, DSI), whose brightness
// is its backlight's; any other display's is set over DDC/CI.
function isInternal(name) {
  return /^(eDP|LVDS|DSI)-/.test(String(name || ""))
}

// The display the brightness keys act on, of the <screens> in use (their
// names): the focused one, as Hyprland names it, while it is in use. That is
// the one under the pointer, as focus follows it from display to display.
// Quickshell's record of it can be empty or out of date once displays have
// come and gone (with the lid shut and one monitor, Hyprland says nothing
// more while the pointer stays on it), so then: the one display in use, or
// the laptop's own panel among them, or the first of them. With no display
// known, the focused one as named, or "".
function brightnessTarget(focused, screens) {
  focused = String(focused || "")
  var names = (screens || []).map(String)
  if (focused !== "" && names.indexOf(focused) >= 0) return focused
  if (names.length === 1) return names[0]
  for (var i = 0; i < names.length; i++) {
    if (isInternal(names[i])) return names[i]
  }
  return names.length > 0 ? names[0] : focused
}

// What nova-brightness-display-ddc takes for a key, on an external display.
function ddcStep(key) {
  var steps = { "up": "+5%", "down": "5%-", "up-fine": "+1%", "down-fine": "1%-", "max": "100%", "min": "1%" }
  return steps[key] || ""
}

// The keyboard backlight's level a key moves to from <current> out of <max>:
// a tenth of the range at a time (at least one level), up to the top and down
// to off; cycle goes round past the top to off.
function keyboardStep(current, max, key) {
  var step = Math.max(1, Math.floor(max / 10))
  if (key === "up") return Math.min(max, current + step)
  if (key === "down") return Math.max(0, current - step)
  if (key === "cycle") return current + step <= max ? current + step : 0
  return current
}

// Whether a held keyboard backlight key has further to go from <level>:
// cycle is one press.
function keyboardMore(level, max, key) {
  if (key === "up") return level < max
  if (key === "down") return level > 0
  return false
}
