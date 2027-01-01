.pragma library
.import "../../Commons/ClockFormat.js" as ClockFormat

// Date & Time's words and checks. <time> is `nova time --json`: {zone, city,
// country, ntp, canNtp, synced, automaticZone}.

function networkText(time) {
  if (time.canNtp === false) return "This needs systemd-timesyncd or chrony"
  return time.ntp === true && time.synced !== true ? "Waiting for a time server" : ""
}

// "Rome, Italy"; "UTC"
function placeText(time) {
  return [time.city || time.zone, time.country].filter(Boolean).join(", ")
}

// The automatic zone is that of the weather's place, which it has only while
// the weather is in the menu bar.
function automaticZoneText(on, weatherShown) {
  if (weatherShown) return on ? "Follows the weather's place" : ""
  return on ? "It stays as it is while the weather is not in the menu bar" : "This needs the weather in the menu bar"
}

// "Thursday 3 December 2026, 22:40"
function nowText(now, twentyFour) {
  return Qt.formatDateTime(now, "dddd d MMMM yyyy, " + ClockFormat.timePattern(twentyFour))
}

// `nova time zones --json` to pick from (PickSheet).
function zoneChoices(zones) {
  return (zones || []).map(zone => ({ value: zone.zone, name: zone.city || zone.zone, detail: zone.country || "" }))
}

// What is wrong with a day and a time typed; "" for nothing.
function clockProblem(day, hour, twentyFour) {
  const typed = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(day || "").trim())
  if (!typed) return "A date is a year, a month and a day: 2026-12-03"
  const date = new Date(Number(typed[1]), Number(typed[2]) - 1, Number(typed[3]))
  if (date.getMonth() !== Number(typed[2]) - 1 || date.getDate() !== Number(typed[3])) return "There is no such day"
  if (ClockFormat.typedMinutes(hour, twentyFour) >= 0) return ""
  return twentyFour ? "A time is hours and minutes: 22:40" : "A time is hours, minutes, and AM or PM: 10:40 PM"
}
