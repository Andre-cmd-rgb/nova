.pragma library
.import "../../Commons/ClockFormat.js" as ClockFormat
// Date & Time's words and checks, apart from its page. <time> is
// `nova time --json`: { zone, city, country, ntp, canNtp, synced,
// automaticZone }.

// How network time is doing, under its switch.
function networkText(time) {
  if (!time || time.canNtp === false) return "No network time service is installed"
  if (time.ntp !== true) return ""
  return time.synced === true ? "Synchronised with a time server" : "Not synchronised yet"
}

// The zone in use, by its place: "Rome, Italy"; "UTC".
function placeText(time) {
  if (!time || !time.zone) return ""
  const city = time.city || time.zone
  return time.country ? city + ", " + time.country : city
}

// What the automatic time zone does, under its switch: it follows the
// weather's place, which it has only while the weather is in the menu bar,
// and only for an account that may set the zone with no password asked
// (`nova time --json`'s canAutomaticZone: an administrator's).
function automaticZoneText(on, weatherShown, allowed) {
  if (allowed === false) return "Only an administrator's account can set it automatically"
  if (weatherShown) return "Follows the weather's place"
  return on ? "Does nothing while the weather is not in the menu bar" : "Needs the weather in the menu bar: Settings → Menu Bar"
}

// The date and time shown: "Thursday 3 December 2026, 22:40", on the bar
// clock's hours.
function nowText(now, twentyFour) {
  return Qt.formatDateTime(now, "dddd d MMMM yyyy, " + ClockFormat.timePattern(twentyFour))
}

// `nova time zones --json` to pick from: by city, the country beside it.
function zoneChoices(zones) {
  return (zones || []).map(function (z) {
    return { value: z.zone, name: z.city || z.zone, detail: z.country || "" }
  })
}

// What is wrong with a day and a time typed to set the clock to: the day
// as nova time takes it (YYYY-MM-DD), the time on the clock's hours
// (ClockFormat.typedMinutes); "" for none.
function clockProblem(day, hour, twentyFour) {
  const d = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(day || "").trim())
  if (!d) return "A date is year, month and day, as 2026-12-03"
  const date = new Date(Number(d[1]), Number(d[2]) - 1, Number(d[3]))
  if (date.getFullYear() !== Number(d[1]) || date.getMonth() !== Number(d[2]) - 1 || date.getDate() !== Number(d[3]))
    return "There is no such day"
  if (ClockFormat.typedMinutes(hour, twentyFour) >= 0) return ""
  return twentyFour ? "A time is hours and minutes on a 24-hour clock, as 22:40" : "A time is hours, minutes and AM or PM, as 10:40 PM"
}
