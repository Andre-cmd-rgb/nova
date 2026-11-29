.pragma library

// How long the computer waits, unused, before the screensaver and before it
// locks: shell.json's idle.screensaver and idle.lock, in seconds, as the
// idle service goes by them and Settings → Lock Screen shows them. A number
// is that many whole seconds, and 0 or less is never; anything else (no
// value, null, "600", true) is the default. That is how `nova idle lock`,
// `nova idle screensaver` and `nova settings state` read them too: the idle
// service once took null for 0, and so never locked, while those said
// "5 min".
//
// The defaults are Nova's shell.json's (data/defaults/shell.json), which a
// user's shell.json without them goes by; tests/unit/shell/single-source.bats
// holds the two to the same.
var DEFAULTS = { screensaver: 180, lock: 300 }

// <value>, idle.<which> as shell.json has it, in seconds; 0 for never.
function seconds(value, which) {
  if (typeof value !== "number" || !isFinite(value)) return DEFAULTS[which]
  return Math.max(0, Math.floor(value))
}
