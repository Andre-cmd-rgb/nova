.pragma library

// How long the computer waits, unused, before the screensaver and before it
// locks, and how long the screens stay on under the lock: shell.json's
// idle.screensaver, idle.lock, idle.screenOff (plugged in) and
// idle.screenOffOnBattery, in seconds, as the idle service and the lock go by
// them and Settings → Lock Screen shows them. A number is that many whole
// seconds, and 0 or less is never; anything else (no value, null, "600",
// true) is the default. That is how `nova idle lock`, `nova idle
// screensaver`, `nova idle screen-off` and `nova settings state` read them
// too: the idle service once took null for 0, and so never locked, while
// those said "5 min".
//
// The defaults are Nova's shell.json's (data/defaults/shell.json), which a
// user's shell.json without them goes by; tests/unit/shell/single-source.bats
// holds the two to the same.
var DEFAULTS = { screensaver: 180, lock: 300, screenOff: 300, screenOffOnBattery: 60 }

// <value>, idle.<which> as shell.json has it, in seconds; 0 for never.
function seconds(value, which) {
  if (typeof value !== "number" || !isFinite(value)) return DEFAULTS[which]
  return Math.max(0, Math.floor(value))
}

// How long the screens stay on under the lock after the last key or touch,
// in seconds, 0 for never: the boot's lock, Super+Ctrl+L, the lid and the idle
// lock alike. Plugged in it is idle.screenOff, five minutes, as a lock screen
// left on a desk costs no battery; on battery idle.screenOffOnBattery, one
// minute. <times> is shell.json's idle; <onBattery>, whether the computer
// runs on its battery now (UPower's word: a desktop never does).
function screenOff(times, onBattery) {
  var which = onBattery ? "screenOffOnBattery" : "screenOff"
  return seconds(times ? times[which] : undefined, which)
}

// The time <seconds> as Settings → Lock Screen offers it: "never", or whole
// minutes.
function chosen(seconds) {
  return seconds <= 0 ? "never" : String(Math.ceil(seconds / 60))
}

// What Settings → Lock Screen offers for a time: <minutes>, then Never, with
// the time set now, <seconds>, among them in its place when it is none of
// them, as `nova idle screen-off battery 3` sets, so that it shows chosen.
function choices(minutes, seconds) {
  var all = minutes.slice()
  var now = Number(chosen(seconds))
  if (now > 0 && all.indexOf(now) < 0) {
    all.push(now)
    all.sort(function (a, b) { return a - b })
  }
  return all.map(function (m) { return { value: String(m), label: m + " min" } })
    .concat([{ value: "never", label: "Never" }])
}
