.pragma library

// The battery's charge as the shell shows it (Charge.qml), from what UPower says.
//
// A charger lets a full battery rest and tops it up only after it has fallen a
// few percent: at 95% or more, plugged in and done, it reads 100%. One held by a
// charge limit reads what it holds.
//
// Where the battery has been seen to run out before its gauge's zero, that
// point is 0%.

// A stopped charge is a rest from here up, in percent (as in nova-battery-info).
var REST_FROM = 95

// The warning, and the end of Caffeine on battery, in percent shown.
var LOW = 10

// A learned point above this is no point (Battery Life's EMPTY_MAX).
var LEARNED_MAX = 0.25

// `nova battery empty --json` ({"percent":11.18,"runs":2,"hibernate":14.4}) as
// fractions of the gauge: where it counts as empty, and where Nova hibernates;
// 0 for nothing learned.
function learned(text) {
  var found = { empty: 0, hibernate: 0 }
  var given
  try {
    given = JSON.parse(String(text || ""))
  } catch (e) {
    return found
  }
  if (!given || typeof given !== "object") return found
  function fraction(value) {
    var number = Number(value) / 100
    return isFinite(number) && number > 0 && number <= LEARNED_MAX ? number : 0
  }
  found.empty = fraction(given.percent)
  found.hibernate = found.empty > 0 ? fraction(given.hibernate) : 0
  if (found.hibernate < found.empty) found.hibernate = 0
  return found
}

// <fraction> of the gauge on the scale from <empty> to full, 0 to 1. A charge
// <limit> (0 for none) reads as itself.
function shown(fraction, empty, limit) {
  var value = Number(fraction)
  if (!isFinite(value)) return 0
  var zero = Number(empty) > 0 && Number(empty) < 1 ? Number(empty) : 0
  var top = Number(limit) > zero && Number(limit) < 1 ? Number(limit) : 1
  var scaled = value >= top ? value : (value - zero) / (top - zero) * top
  return Math.max(0, Math.min(1, scaled))
}

// <fullyCharged> is UPower's word.
function resting(fraction, plugged, fullyCharged, limited) {
  return plugged === true && fullyCharged === true && limited !== true
    && Math.round(Number(fraction) * 100) >= REST_FROM
}

function level(fraction, plugged, fullyCharged, limited, empty, limit) {
  if (resting(fraction, plugged, fullyCharged, limited)) return 1
  return shown(fraction, empty, limit)
}

function low(percent, draining) {
  return draining === true && Number(percent) >= 0 && Number(percent) <= LOW
}

// <hibernate> is learned()'s; at 0 UPower's own action is the one.
function critical(fraction, draining, hibernate) {
  return draining === true && Number(hibernate) > 0 && Number(fraction) <= Number(hibernate)
}
