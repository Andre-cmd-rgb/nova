.pragma library

// The clock's format, and the two choices Settings → Date & Time makes of it:
// a 24-hour or a 12-hour clock, and the date shown or not. The format is the
// bar clock's own setting (nova.clock's `format` in shell.json, as `nova bar
// set nova.clock format` writes it), a Qt date-time format: Settings changes
// that one string, and every time of day the shell shows (the calendar, its
// reminders, Settings' own lines, Battery's chart, the file picker) takes
// its hours from it, so that the bar and the rest never disagree. A format
// with no hours ("d MMMM yyyy") cannot say which clock is wanted: the
// clock's `hours` (12 or 24) keeps the choice for it, written beside every
// format Settings or the clock's right click writes.
// tests/unit/shell/single-source.bats finds a place that picks its hours
// another way.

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

// The hours <format> shows: 12 for h or hh with an AM/PM mark, 24 for H or
// HH, or h without a mark, which Qt shows on 24 hours ("h:mm" is 22:40);
// 0 for none.
function hours(format) {
  var list = tokens(format)
  for (var i = 0; i < list.length; i++) {
    if (letter(list[i]) === "H") return 24
    if (letter(list[i]) === "h") return list.some(isMark) ? 12 : 24
  }
  return 0
}

// Whether <format> keeps a 24-hour clock: the hours it shows, and for one
// without hours (a date alone) <kept>, the clock's `hours`: a 12-hour clock
// only where that is 12.
function twentyFourHour(format, kept) {
  var shown = hours(format)
  return shown === 0 ? Number(kept) !== 12 : shown === 24
}

// The clock's `hours` for a choice: 24 or 12.
function keptHours(twentyFour) {
  return twentyFour ? 24 : 12
}

// Spaces doubled where a part went, and spaces at either end, taken out.
function spaced(list) {
  var out = []
  for (var i = 0; i < list.length; i++) {
    if (isSpace(list[i]) && (out.length === 0 || isSpace(out[out.length - 1]))) continue
    out.push(list[i])
  }
  while (out.length > 0 && isSpace(out[out.length - 1])) out.pop()
  return out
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

// The pattern for a time of day alone, on the clock's hours.
function timePattern(twentyFour) {
  return twentyFour ? "HH:mm" : "h:mm AP"
}

// <when> (a Date, or milliseconds) as a time of day on the clock's hours:
// "22:40", "10:40 PM".
function timeOf(when, twentyFour) {
  return Qt.formatTime(new Date(when), timePattern(twentyFour))
}

// An hour alone, as a chart or a day's grid marks it: "22:00", "10 PM".
function hourOf(hour, twentyFour) {
  var at = ((Math.floor(Number(hour)) % 24) + 24) % 24
  return Qt.formatTime(new Date(2000, 0, 1, isFinite(at) ? at : 0), twentyFour ? "HH:mm" : "h AP")
}

// A time of day as a command takes it and a file keeps it, whatever the
// clock shows: on 24 hours, "07:30"; from the minutes since midnight.
function written(minutes) {
  var at = ((Math.round(Number(minutes)) % 1440) + 1440) % 1440
  var hour = Math.floor(at / 60)
  var minute = at % 60
  return (hour < 10 ? "0" : "") + hour + (minute < 10 ? ":0" : ":") + minute
}

// The minutes since midnight a written time ("7:30", "07:30") is; -1 for
// one that is not one.
function minutesOf(text) {
  var match = /^([01]?[0-9]|2[0-3]):([0-5][0-9])$/.exec(String(text === undefined || text === null ? "" : text))
  return match ? Number(match[1]) * 60 + Number(match[2]) : -1
}

// The minutes since midnight a time typed on the clock's hours is: on 24
// hours, "22:40" or "7:05"; on 12, "10:40 PM", the mark in either case,
// with a space or not (a no-break one too, as one copied from an app that
// writes the time with ICU has), with dots or not ("10:40pm", "10:40 p.m."). A time
// with a mark is read on 12 hours whichever the clock's; one without, on
// 12, is none, as it could be either. -1 for none.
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

// A written time as the clock shows one; as it is where it is none.
function shownTime(text, twentyFour) {
  var minutes = minutesOf(text)
  return minutes < 0 ? String(text) : timeOf(new Date(2000, 0, 1, 0, minutes), twentyFour)
}

// ---------------------------------------------------------------- the date

// Whether <format> shows the date: the day of the month, the month or the
// year.
function showsDate(format) {
  return tokens(format).some(isDate)
}

// <format> with the date or without it. Shown, "d MMM" goes after the
// weekday, else before the time, and a weekday's full name is cut to its
// short one, as in Nova's "ddd d MMM HH:mm"; taken away, everything from
// the date's first part to its last goes, with the commas and spaces
// before it ("dddd, d MMMM 'at' HH:mm" is "dddd 'at' HH:mm"), and a short
// weekday left alone is written out again. What would be left with neither
// a time nor a weekday is the time alone, on <kept> hours (the clock's
// `hours`) where the format has none.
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
  // What stood between the part before the date and the date goes with it:
  // a space is put back where something stays on both sides.
  var before = list.slice(0, first)
  while (before.length > 0 && before[before.length - 1].kind === "other" && /[\s,.\-\/]/.test(before[before.length - 1].text)) before.pop()
  var after = trimmed(list.slice(last + 1))
  var left = before.length > 0 && after.length > 0 ? before.concat([{ kind: "other", text: " " }], after) : before.concat(after)
  var rest = spaced(trimmed(left)).map(function (token) { return isWeekday(token) ? { kind: "field", text: "dddd" } : token })
  if (!rest.some(function (token) { return isHour(token) || isWeekday(token) })) return timePattern(twentyFourHour(format, kept))
  return joined(rest)
}

// ------------------------------------------------------ where it is kept

// The bar clock's entry in <config>, shell.json as the shell has it: the
// first that is not switched off (`off`), else the first that is, as
// nova-shell-config's CLOCK_ENTRY reads it for nova-settings and the
// commands; null for none. A bare "nova.clock" is an entry with Nova's
// format, as the bar has it. A clock taken off the bar keeps its entry, and
// with it the hours every time of day follows: hidden, it still says 12 or
// 24.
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

// Its format, else Nova's.
function formatIn(config) {
  var entry = entryIn(config)
  return entry && typeof entry.format === "string" && entry.format !== "" ? entry.format : DEFAULT
}

// Whether every time of day is on 24 hours, by <config>'s clock: its format,
// and its `hours` for a format without any.
function twentyFourIn(config) {
  var entry = entryIn(config)
  return twentyFourHour(formatIn(config), entry ? entry.hours : undefined)
}
