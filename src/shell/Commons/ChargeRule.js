.pragma library

// The battery's charge as the shell shows it (Charge.qml), from what UPower says.
//
// A charger lets a full battery rest and tops it up only after it has fallen a
// few percent: at 95% or more, plugged in and done, it reads 100%. One held by a
// charge limit reads what it holds.

// A stopped charge is a rest from here up, in percent (as in src/battery).
var REST_FROM = 95

// The warning, and the end of Caffeine on battery, in percent shown.
var LOW = 10

// 0 to 1, of the gauge's <fraction>; <fullyCharged> is UPower's word.
function level(fraction, plugged, fullyCharged, limited) {
  var value = Number(fraction)
  if (!isFinite(value)) return 0
  if (plugged && fullyCharged && !limited && Math.round(value * 100) >= REST_FROM) return 1
  return Math.max(0, Math.min(1, value))
}

function low(percent, draining) {
  return draining === true && Number(percent) >= 0 && Number(percent) <= LOW
}

// Whether a limit is on, by `nova battery limit --json`; an answer that cannot
// be read is none.
function limited(text) {
  try {
    return JSON.parse(text).on === true
  } catch (e) {
    return false
  }
}
