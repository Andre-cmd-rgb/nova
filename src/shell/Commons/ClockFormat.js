.pragma library

// The clock's format, and the two choices Settings → Date & Time makes of it:
// a 24-hour or a 12-hour clock, and the date shown or not. The format is the
// bar clock's own setting (nova.clock's `format` in shell.json, as `nova bar
// set nova.clock format` writes it), a Qt date-time format: Settings changes
// that one string, and every time of day the shell shows (the calendar, its
// reminders, Settings' own lines) takes its hours from it, so that the bar
// and the rest never disagree. tests/unit/shell/single-source.bats finds a
// place that picks its hours another way.

// Nova's format, data/defaults/shell.json's, and the bar's without one.
var DEFAULT = "dddd HH:mm"

// ------------------------------------------------------------ the tokens

// <format> in pieces: { kind, text }, where kind is "field" (a run of one
// letter, as Qt reads it: "dddd", "HH", "AP"), "quote" (text in quotes, as
// written) or "other" (anything else, a character a piece).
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
// The minutes, seconds and their parts, which the AM/PM mark follows.
function isTimePart(token) { return isHour(token) || letter(token) === "m" || letter(token) === "s" || letter(token) === "z" }
// The day of the month, the month, the year, and Nova's ISO week (ww); a
// weekday's name (ddd, dddd) is no date by itself.
function isDate(token) {
  var l = letter(token)
  return (l === "d" && token.text.length <= 2) || l === "M" || l === "y" || l === "w"
}
function isWeekday(token) { return letter(token) === "d" && token.text.length >= 3 }
function isSpace(token) { return token.kind === "other" && /\s/.test(token.text) }

// Whitespace and the punctuation between parts, taken off both ends.
function trimmed(list) {
  var out = list.slice()
  while (out.length > 0 && out[0].kind === "other" && /[\s,.\-\/]/.test(out[0].text)) out.shift()
  while (out.length > 0 && out[out.length - 1].kind === "other" && /[\s,.\-\/]/.test(out[out.length - 1].text)) out.pop()
  return out
}

// --------------------------------------------------------------- the hours

// The hours <format> shows: 24 (H, HH), 12 (h, hh), or 0 for none.
function hours(format) {
  var list = tokens(format)
  for (var i = 0; i < list.length; i++) {
    if (letter(list[i]) === "H") return 24
    if (letter(list[i]) === "h") return 12
  }
  return 0
}

// Whether <format> keeps a 24-hour clock: one without hours (a date alone)
// counts as one, as Nova's own format does.
function twentyFourHour(format) {
  return hours(format) !== 12
}

// <format> on a 24-hour clock (HH, no AM/PM) or a 12-hour one (h, then AP
// after the time): "dddd HH:mm" and "dddd h:mm AP" each give the other. One
// without hours is left as it is.
function withTwentyFourHour(format, twentyFour) {
  var list = tokens(format)
  if (hours(format) === 0) return joined(list)
  var out = []
  var i
  if (twentyFour) {
    for (i = 0; i < list.length; i++) {
      if (isMark(list[i])) {
        // The space before the mark goes with it.
        while (out.length > 0 && isSpace(out[out.length - 1])) out.pop()
        continue
      }
      out.push(isHour(list[i]) ? { kind: "field", text: "HH" } : list[i])
    }
    return joined(out)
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

// The pattern for a time of day alone, on the clock's hours.
function timePattern(twentyFour) {
  return twentyFour ? "HH:mm" : "h:mm AP"
}

// ---------------------------------------------------------------- the date

// Whether <format> shows the date: the day of the month, the month or the
// year.
function showsDate(format) {
  return tokens(format).some(isDate)
}

// <format> with the date or without it. Shown, "d MMM" goes before the
// time, and a weekday's full name is cut to its short one, as in Nova's
// "ddd d MMM HH:mm"; taken away, everything from the date's first part to
// its last goes, and a short weekday left alone is written out again. What
// would be left with neither a time nor a weekday is the time alone.
function withDate(format, shown) {
  var list = tokens(format)
  var i
  if (shown) {
    if (list.some(isDate)) return joined(list)
    var at = -1
    for (i = 0; i < list.length; i++) if (isHour(list[i])) { at = i; break }
    var out = list.map(function (token) { return isWeekday(token) ? { kind: "field", text: "ddd" } : token })
    var date = tokens("d MMM ")
    if (at < 0) return joined(trimmed(out).concat(tokens(" d MMM")))
    return joined(out.slice(0, at).concat(date, out.slice(at)))
  }
  var first = -1
  var last = -1
  for (i = 0; i < list.length; i++) {
    if (!isDate(list[i])) continue
    if (first < 0) first = i
    last = i
  }
  if (first < 0) return joined(list)
  var left = trimmed(list.slice(0, first).concat(list.slice(last + 1)))
  // Two pieces apart where the date was: one space between them.
  var rest = []
  for (i = 0; i < left.length; i++) {
    if (isSpace(left[i]) && rest.length > 0 && isSpace(rest[rest.length - 1])) continue
    rest.push(isWeekday(left[i]) ? { kind: "field", text: "dddd" } : left[i])
  }
  if (!rest.some(function (token) { return isHour(token) || isWeekday(token) })) return timePattern(twentyFourHour(format))
  return joined(rest)
}

// ------------------------------------------------------ where it is kept

// The bar clock's format in <config>, shell.json as the shell has it: its
// first entry's, else Nova's.
function formatIn(config) {
  var layout = config && config.bar && config.bar.layout ? config.bar.layout : {}
  var sections = ["left", "center", "right"]
  for (var s = 0; s < sections.length; s++) {
    var list = Array.isArray(layout[sections[s]]) ? layout[sections[s]] : []
    for (var i = 0; i < list.length; i++) {
      var entry = list[i]
      if (entry && entry.id === "nova.clock")
        return typeof entry.format === "string" && entry.format !== "" ? entry.format : DEFAULT
    }
  }
  return DEFAULT
}
