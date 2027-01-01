.pragma library

// shell.json's idle times, in seconds: how long until it locks, how long the
// screens stay on under the lock, and how long after that, on battery, the
// computer sleeps. 0 or less is never, and anything that is no number is the
// default; `nova idle lock` and Settings read them so too. The defaults are
// data/defaults/shell.json's.
var DEFAULTS = { lock: 300, screenOff: 300, screenOffOnBattery: 60, sleepOnBattery: 900 }

function seconds(value, which) {
  if (typeof value !== "number" || !isFinite(value)) return DEFAULTS[which]
  return Math.max(0, Math.floor(value))
}

// <times> is shell.json's idle; <onBattery> UPower's word.
function screenOff(times, onBattery) {
  var which = onBattery ? "screenOffOnBattery" : "screenOff"
  return seconds(times ? times[which] : undefined, which)
}

// From dark screens to sleep: on battery only.
function sleep(times, onBattery) {
  return onBattery ? seconds(times ? times.sleepOnBattery : undefined, "sleepOnBattery") : 0
}

// "never", or whole minutes.
function chosen(seconds) {
  return seconds <= 0 ? "never" : String(Math.ceil(seconds / 60))
}

// <minutes>, then Never, with the time set now among them.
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
