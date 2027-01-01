.pragma library

// The bar clock's format (nova.clock's `format` in shell.json, a Qt date-time
// format), and the two choices Settings makes of it: 12 or 24 hours, and the
// date shown or not. Every time of day the shell shows takes its hours from
// here. A format with no hours cannot say which: the clock's `hours` (12 or 24)
// keeps the choice for it.

// As in data/defaults/shell.json.
var DEFAULT = "dddd HH:mm"

// <format> in pieces, { kind, text }: "field" (a run of one letter, or AP),
// "quote" (text in quotes, as written) or "other" (one character).
function tokens(format) {
  var text = String(format === undefined || format === null ? "" : format)
  var out = []
  var i = 0
  while (i < text.length) {
    var c = text[i]
    if (c === "'") {
      // To the closing quote; '' inside is a quote itself.
      var end = i + 1
      while (end < text.length) {
        if (text[end] === "'" && text[end + 1] === "'") end += 2
        else if (text[end] === "'") break
        else end += 1
      }
      out.push({ kind: "quote", text: text.slice(i, Math.min(end + 1, text.length)) })
      i = end + 1
    } else if (/[A-Za-z]/.test(c)) {
      var run = i + 1
      // AP, ap, Ap and aP are one field, the AM/PM mark.
      if ((c === "A" || c === "a") && (text[run] === "P" || text[run] === "p")) run += 1
      else while (run < text.length && text[run] === c) run += 1
      out.push({ kind: "field", text: text.slice(i, run) })
      i = run
    } else {
      out.push({ kind: "other", text: c })
      i += 1
    }
  }
  return out
}

function joined(list) {
  return list.map(function (token) { return token.text }).join("")
}

function letter(token) {
  return token.kind === "field" ? token.text[0] : ""
}

function isHour(token) { return letter(token) === "h" || letter(token) === "H" }
function isMark(token) { return token.kind === "field" && /^[Aa][Pp]?$/.test(token.text) }
function isTimePart(token) { return isHour(token) || letter(token) === "m" || letter(token) === "s" || letter(token) === "z" }
// A weekday's name is no date by itself; ww is Nova's ISO week.
function isDate(token) {
  var l = letter(token)
  return (l === "d" && token.text.length <= 2) || l === "M" || l === "y" || l === "w"
}
function isWeekday(token) { return letter(token) === "d" && token.text.length >= 3 }
function isSpace(token) { return token.kind === "other" && /\s/.test(token.text) }

function trimmed(list) {
  var out = list.slice()
  while (out.length > 0 && out[0].kind === "other" && /[\s,.\-\/]/.test(out[0].text)) out.shift()
  while (out.length > 0 && out[out.length - 1].kind === "other" && /[\s,.\-\/]/.test(out[out.length - 1].text)) out.pop()
  return out
}

// 12 for h with an AM/PM mark; 24 for H, or h without one, which Qt shows on 24
// hours; 0 for none.
function hours(format) {
  var list = tokens(format)
  for (var i = 0; i < list.length; i++) {
    if (letter(list[i]) === "H") return 24
    if (letter(list[i]) === "h") return list.some(isMark) ? 12 : 24
  }
  return 0
}

// Whether <format> shows seconds, which then have to move.
function showsSeconds(format) {
  return tokens(format).some(function (token) { return letter(token) === "s" })
}

// <kept>, the clock's `hours`, decides for a format without any.
function twentyFourHour(format, kept) {
  var shown = hours(format)
  return shown === 0 ? Number(kept) !== 12 : shown === 24
}

function keptHours(twentyFour) {
  return twentyFour ? 24 : 12
}

function spaced(list) {
  var out = []
  for (var i = 0; i < list.length; i++) {
    if (isSpace(list[i]) && (out.length === 0 || isSpace(out[out.length - 1]))) continue
    out.push(list[i])
  }
  while (out.length > 0 && isSpace(out[out.length - 1])) out.pop()
  return out
}

// "dddd HH:mm" and "dddd h:mm AP" each give the other.
function withTwentyFourHour(format, twentyFour) {
  var list = tokens(format)
  if (hours(format) === 0) return joined(list)
  var out = []
  var i
  if (twentyFour) {
    // The mark goes, and the space beside it ("AP h:mm" is "HH:mm").
    for (i = 0; i < list.length; i++) {
      if (isMark(list[i])) continue
      out.push(isHour(list[i]) ? { kind: "field", text: "HH" } : list[i])
    }
    return joined(spaced(out))
  }
  var marked = list.some(isMark)
  var last = -1
  for (i = 0; i < list.length; i++) if (isTimePart(list[i])) last = i
  for (i = 0; i < list.length; i++) {
    out.push(isHour(list[i]) ? { kind: "field", text: "h" } : list[i])
    if (i === last && !marked) out.push({ kind: "other", text: " " }, { kind: "field", text: "AP" })
  }
  return joined(out)
}

function timePattern(twentyFour) {
  return twentyFour ? "HH:mm" : "h:mm AP"
}

// In English, as all of Nova's text is, whatever the region's language.
function inEnglish(when, format) {
  return new Date(when).toLocaleString(Qt.locale("en_US"), format)
}

// Whether the region writes the month before the day: 1/31/2027.
function monthFirst(region) {
  return /^[^dy]*M/.test((region || Qt.locale()).dateFormat(1)) // Locale.ShortFormat
}

// A day, the way round the region writes it: "Fri 1 Jan", "Fri, Jan 1".
// <format> has the day before the month.
function dayOf(when, format, region) {
  return inEnglish(when, !monthFirst(region) ? format
    : format.replace(/(^|[^d])d (MMMM?)/, "$1$2 d").replace(/^(dddd?) /, "$1, ").replace(/d (yyyy)/, "d, $1"))
}

// "22:40", "10:40 PM".
function timeOf(when, twentyFour) {
  return inEnglish(when, timePattern(twentyFour))
}

// "22:00", "10 PM".
function hourOf(hour, twentyFour) {
  var at = ((Math.floor(Number(hour)) % 24) + 24) % 24
  return inEnglish(new Date(2000, 0, 1, isFinite(at) ? at : 0), twentyFour ? "HH:mm" : "h AP")
}

// A time of day as a command takes it and a file keeps it: "07:30".
function written(minutes) {
  var at = ((Math.round(Number(minutes)) % 1440) + 1440) % 1440
  var hour = Math.floor(at / 60)
  var minute = at % 60
  return (hour < 10 ? "0" : "") + hour + (minute < 10 ? ":0" : ":") + minute
}

// The minutes since midnight of a written time; -1 for none.
function minutesOf(text) {
  var match = /^([01]?[0-9]|2[0-3]):([0-5][0-9])$/.exec(String(text === undefined || text === null ? "" : text))
  return match ? Number(match[1]) * 60 + Number(match[2]) : -1
}

// The minutes since midnight of a time typed: "22:40", "10:40 PM", "10:40 p.m."
// with a no-break space too. On 12 hours, one without a mark is none, as it
// could be either.
function typedMinutes(text, twentyFour) {
  var line = String(text === undefined || text === null ? "" : text).trim()
  var match = /^([0-9]{1,2}):([0-5][0-9])\s*([AaPp])\.?\s*[Mm]?\.?$/.exec(line)
  if (match) {
    var hour = Number(match[1])
    if (hour < 1 || hour > 12) return -1
    return ((hour % 12) + (/[Pp]/.test(match[3]) ? 12 : 0)) * 60 + Number(match[2])
  }
  return twentyFour ? minutesOf(line) : -1
}

function shownTime(text, twentyFour) {
  var minutes = minutesOf(text)
  return minutes < 0 ? String(text) : timeOf(new Date(2000, 0, 1, 0, minutes), twentyFour)
}

function showsDate(format) {
  return tokens(format).some(isDate)
}

// <format> with "d MMM" after the weekday (cut to its short name) or before the
// time; or without everything from the date's first part to its last. With
// neither a time nor a weekday left, the time alone.
function withDate(format, shown, kept) {
  var list = tokens(format)
  var i
  if (shown) {
    if (list.some(isDate)) return joined(list)
    var out = list.map(function (token) { return isWeekday(token) ? { kind: "field", text: "ddd" } : token })
    var day = -1
    var hour = -1
    for (i = 0; i < out.length; i++) {
      if (day < 0 && isWeekday(out[i])) day = i
      if (hour < 0 && isHour(out[i])) hour = i
    }
    if (day >= 0) return joined(out.slice(0, day + 1).concat(tokens(" d MMM"), out.slice(day + 1)))
    if (hour >= 0) return joined(out.slice(0, hour).concat(tokens("d MMM "), out.slice(hour)))
    return joined(trimmed(out).concat(tokens(" d MMM")))
  }
  var first = -1
  var last = -1
  for (i = 0; i < list.length; i++) {
    if (!isDate(list[i])) continue
    if (first < 0) first = i
    last = i
  }
  if (first < 0) return joined(list)
  // What stood before the date goes with it, for one space.
  var before = list.slice(0, first)
  while (before.length > 0 && before[before.length - 1].kind === "other" && /[\s,.\-\/]/.test(before[before.length - 1].text)) before.pop()
  var after = trimmed(list.slice(last + 1))
  var left = before.length > 0 && after.length > 0 ? before.concat([{ kind: "other", text: " " }], after) : before.concat(after)
  var rest = spaced(trimmed(left)).map(function (token) { return isWeekday(token) ? { kind: "field", text: "dddd" } : token })
  if (!rest.some(function (token) { return isHour(token) || isWeekday(token) })) return timePattern(twentyFourHour(format, kept))
  return joined(rest)
}

// The bar clock's entry in <config> (shell.json): the first not switched off,
// else the first, as a hidden clock still says 12 or 24; null for none.
function entryIn(config) {
  var layout = config && config.bar && config.bar.layout ? config.bar.layout : {}
  var sections = ["left", "center", "right"]
  var hidden = null
  for (var s = 0; s < sections.length; s++) {
    var list = Array.isArray(layout[sections[s]]) ? layout[sections[s]] : []
    for (var i = 0; i < list.length; i++) {
      var entry = list[i] === "nova.clock" ? { id: "nova.clock" } : list[i]
      if (!entry || entry.id !== "nova.clock") continue
      if (entry.off !== true) return entry
      if (hidden === null) hidden = entry
    }
  }
  return hidden
}

function formatIn(config) {
  var entry = entryIn(config)
  return entry && typeof entry.format === "string" && entry.format !== "" ? entry.format : DEFAULT
}

function twentyFourIn(config) {
  var entry = entryIn(config)
  return twentyFourHour(formatIn(config), entry ? entry.hours : undefined)
}
