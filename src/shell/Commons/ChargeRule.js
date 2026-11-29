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

// From where a stopped charge is a rest, in whole percent of the gauge
// (nova-battery-info has the same).
var REST_FROM = 95

// Where the battery is low, in whole percent as it is shown: the warning
// (nova-battery-low), and the end of Caffeine on battery.
var LOW = 10

// What Battery Life learned of where this battery runs out, from its file
// (src/shell/plugins/batterylife, `empty`): <text>, a "key<TAB>value" a
// line. empty is the gauge's charge counted as empty, hibernate the one at
// which Nova hibernates, each 0 to 1 and 0 where nothing is learned.
function learned(text) {
  var found = { empty: 0, hibernate: 0 }
  String(text || "").split("\n").forEach(function (line) {
    var parts = line.split("\t")
    var value = Number(parts[1]) / 100
    if (parts.length !== 2 || !isFinite(value) || value <= 0 || value >= 1) return
    if (parts[0] === "empty") found.empty = value
    if (parts[0] === "hibernate") found.hibernate = value
  })
  if (found.empty === 0) found.hibernate = 0
  return found
}

// The gauge's <fraction> on the scale that runs from <empty> (where this
// battery runs out, 0 where it is the gauge's own zero) to full, 0 to 1.
function shown(fraction, empty) {
  var value = Number(fraction)
  if (!isFinite(value)) return 0
  var zero = Number(empty) > 0 && Number(empty) < 1 ? Number(empty) : 0
  return Math.max(0, Math.min(1, (value - zero) / (1 - zero)))
}

// Whether the battery is resting full: plugged in, charging done by UPower's
// word (fully-charged), no charge limit holding it, and at REST_FROM or more.
// <fraction> is UPower's, 0 to 1.
function resting(fraction, plugged, fullyCharged, limited) {
  return plugged === true && fullyCharged === true && limited !== true
    && Math.round(Number(fraction) * 100) >= REST_FROM
}

// The charge to show, 0 to 1: UPower's <fraction> on the scale from where
// the battery runs out (<empty>, as shown), or 1 while resting.
function level(fraction, plugged, fullyCharged, limited, empty) {
  if (resting(fraction, plugged, fullyCharged, limited)) return 1
  return shown(fraction, empty)
}

// Whether to warn that the battery is low: draining, at LOW or less of the
// whole <percent> shown.
function low(percent, draining) {
  return draining === true && Number(percent) >= 0 && Number(percent) <= LOW
}

// Whether to hibernate: draining, and the gauge's <fraction> down to where
// Nova hibernates (<hibernate>, from learned; 0 for nowhere, where UPower's
// own action, on the gauge's scale, is the one).
function critical(fraction, draining, hibernate) {
  return draining === true && Number(hibernate) > 0 && Number(fraction) <= Number(hibernate)
}
