.pragma library

// The battery's charge as the shell shows it, from what UPower says. Charge.qml
// feeds it UPower's display device; it is apart so that it can be tested, as
// UPower's device cannot be faked.
//
// Plugged in with its charging done, a battery at 95% or more reads full. A
// charger fills the battery and then lets it rest: plugged in again at 96-99%,
// it waits until the charge falls a few percent before it tops it up, which
// spares the battery. A Mac and a phone show that rest as 100%; 99% beside
// "Fully charged" reads as a charge that stuck. A charge limit is different:
// where it stops is the point of it, so a battery a limit holds reads what it
// holds. Below 95% a charge that stopped is not a rest (a charger too weak, a
// battery too warm), and reads as it is. The battery's record keeps the
// figures the battery gives.
//
// Where the battery has been seen to run out before its gauge's zero, the
// charge runs from there: that point is 0%, and the warnings and the
// hibernate go by it (Battery Life's README, "Where the battery runs out").
// Under a charge limit the limit reads as itself, so that a battery the limit
// holds at 80% reads 80%, as Settings and the battery panel say it is held.

// From where a stopped charge is a rest, in whole percent of the gauge
// (nova-battery-info has the same).
var REST_FROM = 95

// Where the battery is low, in whole percent as it is shown: the warning
// (nova-battery-low), and the end of Caffeine on battery.
var LOW = 10

// The most of the gauge Battery Life counts as empty or hibernates at, as a
// fraction (EMPTY_MAX there, and the root half's cap: nova-battery-critical-
// apply does nothing above it). A point above it is no point.
var LEARNED_MAX = 0.25

// What Battery Life learned of where this battery runs out, as `nova battery
// empty --json` gives it once it has checked that its file is this battery's
// (<text>: {"percent":11.18,"runs":2,"hibernate":14.4}, in percent of the
// gauge). empty is the gauge's charge counted as empty, hibernate the one at
// which Nova hibernates, each a fraction, and 0 where nothing is learned or
// the number is out of bounds (above LEARNED_MAX, or a hibernate below the
// empty point). A battery that ran out once, or stopped short, can have a
// hibernate with no empty point: the scale stays the gauge's.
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
  found.hibernate = fraction(given.hibernate)
  if (found.hibernate > 0 && found.hibernate < found.empty) found.hibernate = 0
  return found
}

// The gauge's <fraction> on the scale that runs from <empty> (where this
// battery runs out, 0 where it is the gauge's own zero) to full, 0 to 1.
// Under a charge limit (<limit>, a fraction short of full; 0 for none) the
// limit is fixed: the scale runs from the empty point to the limit, which
// reads as itself, and above it the gauge's own.
function shown(fraction, empty, limit) {
  var value = Number(fraction)
  if (!isFinite(value)) return 0
  var zero = Number(empty) > 0 && Number(empty) < 1 ? Number(empty) : 0
  var top = Number(limit) > zero && Number(limit) < 1 ? Number(limit) : 1
  var scaled = value >= top ? value : (value - zero) / (top - zero) * top
  return Math.max(0, Math.min(1, scaled))
}

// Whether the battery is resting full: plugged in, charging done by UPower's
// word (fully-charged), no charge limit holding it, and at REST_FROM or more.
// <fraction> is UPower's, 0 to 1.
function resting(fraction, plugged, fullyCharged, limited) {
  return plugged === true && fullyCharged === true && limited !== true
    && Math.round(Number(fraction) * 100) >= REST_FROM
}

// The charge to show, 0 to 1: UPower's <fraction> on the scale from where
// the battery runs out (<empty>) to full, a charge <limit> fixed (as shown),
// or 1 while resting.
function level(fraction, plugged, fullyCharged, limited, empty, limit) {
  if (resting(fraction, plugged, fullyCharged, limited)) return 1
  return shown(fraction, empty, limit)
}

// Whether to warn that the battery is low: draining, at LOW or less of the
// whole <percent> shown.
function low(percent, draining) {
  return draining === true && Number(percent) >= 0 && Number(percent) <= LOW
}

// Whether to hibernate: draining, and the gauge's <fraction> down to where
// Nova hibernates (<hibernate>, from learned; 0 for nowhere, where UPower's
// own action, on the gauge's scale, is the one). The battery service acts on
// it once a discharge, after a notice (services/battery).
function critical(fraction, draining, hibernate) {
  return draining === true && Number(hibernate) > 0 && Number(fraction) <= Number(hibernate)
}
