.pragma library

// What the OSD shows for a request, and where on its card: an icon, and a
// level with its readout or a few words. Requests come from nova-osd, every
// field a string, and from the shell's keys and panels, with numbers.

// Icons by the names callers give. What is no name is a glyph, shown as it is.
var ICONS = {
  "volume-muted": "\u{EEE8}", "volume-low": "\u{F026}", "volume-medium": "\u{F027}", "volume-high": "\u{F028}",
  "microphone": "\u{F036C}", "microphone-muted": "\u{F036D}",
  "brightness": "\u{F0379}", "keyboard": "\u{F030C}", "touchpad": "\u{F07F8}",
  "reboot": "\u{F0709}", "shutdown": "\u{F0425}", "logout": "\u{F0343}",
  "media-source": "\u{F075A}", "media-play": "\u{F040A}", "media-pause": "\u{F03E4}", "media-next": "\u{F04AD}", "media-previous": "\u{F04AE}"
}

// The speaker by the level: the first of these it is at or under, else its
// three waves.
var SPEAKER = [[0, "volume-muted"], [33, "volume-low"], [66, "volume-medium"]]

// Without an icon it knows, a level (<percent>, -1 for a message) is the
// speaker's, and a message has none.
function glyphFor(name, percent) {
  if (Object.prototype.hasOwnProperty.call(ICONS, name)) return ICONS[name]
  if (name !== "" && !/^[\w-]+$/.test(name)) return name
  if (percent < 0) return ""
  const band = SPEAKER.find(([most]) => percent <= most)
  return ICONS[band ? band[1] : "volume-high"]
}

// A request, { icon, message, value, max, progressText, duration }, each
// optional, as the card shows it: its <glyph>; whether it shows a <level> (a
// value and no message), and the share of it that is filled, <fill>, 0 to 1;
// its <words>, the message or the level's readout; and its <duration>, in
// ms, 0 to stay until it is closed.
function parse(request) {
  const message = String(request.message || "")
  const max = Math.max(1, parseInt(request.max, 10) || 100)
  const number = parseInt(request.value, 10)
  const level = !isNaN(number) && message === ""
  const value = level ? Math.min(max, Math.max(0, number)) : 0
  const percent = level ? Math.round(value * 100 / max) : -1
  const duration = parseInt(request.duration, 10)
  return {
    glyph: glyphFor(String(request.icon || ""), percent),
    level: level,
    fill: value / max,
    words: message || (level ? String(request.progressText || percent + "%") : ""),
    duration: isNaN(duration) ? 1200 : Math.max(0, duration)
  }
}

// Where the pieces go, from the left of the pill's row, for a face of
// parse() and what the OSD measured: the icon's <ink>, the widest level
// icon's (<widestInk>), the most an icon is given (<inkMax>), the widest
// <readout>, the <words>, and the pill's <gap>, <bar> and <wordsMax>. Beside
// a level the icon and the readout have the room of the widest, so that the
// bar stays put as the speaker's waves come and go.
function layout(face, sizes) {
  const ink = Math.min(Math.ceil(sizes.ink), sizes.inkMax)
  const column = face.level ? Math.min(Math.max(ink, Math.ceil(sizes.widestInk)), sizes.inkMax) : ink
  const barX = column > 0 ? column + sizes.gap : 0
  const textX = face.level ? barX + sizes.bar + sizes.gap : barX
  const textWidth = face.level ? Math.ceil(sizes.readout) : Math.min(Math.ceil(sizes.words), sizes.wordsMax)
  return {
    ink: ink,
    column: column,
    barX: barX,
    textX: textX,
    textWidth: textWidth,
    width: face.level || face.words !== "" ? textX + textWidth : column
  }
}
