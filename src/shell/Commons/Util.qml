pragma Singleton
import QtQuick
import Quickshell

// Nova's small helpers, for the shell and its plugins alike. None keeps
// state: what has state is Color, Style or a service.
QtObject {
  // ------------------------------------------------- numbers and colours

  // <amount> as an opacity, from 0 to 1; what is not a number is 0.
  function clampAlpha(amount) {
    const n = Number(amount)
    if (!isFinite(n)) return 0
    return n < 0 ? 0 : n > 1 ? 1 : n
  }

  // How much bigger than its usual size a window like Settings opens on a
  // screen <width> x <height>, with the interface scaled by <scale>: 1 up to
  // 1600 wide, a quarter more from 2400. A screen counts by the smaller of its
  // width and its 16:9 height.
  function windowGrowth(width, height, scale) {
    const s = Number(scale) > 0 ? Number(scale) : 1
    const w = Number(width) / s
    const h = Number(height) * 16 / 9 / s
    if (!isFinite(w) || !isFinite(h)) return 1
    const reach = Math.min(w, h)
    return 1 + 0.25 * Math.max(0, Math.min(1, (reach - 1600) / 800))
  }

  // The name of a control for a screen reader, when it has none of its own: the
  // label of the row that holds it, else its section's title.
  function nameAbove(item) {
    for (let above = item.parent; above; above = above.parent) {
      const words = above.label || above.title
      if (words && typeof words === "string") return words
    }
    return ""
  }

  // A list's cursor moved by <step> over <length> rows: an arrow (a step of
  // one) wraps round the ends, a page stops at them.
  function stepIndex(at, step, length) {
    if (Math.abs(step) !== 1) return Math.max(0, Math.min(length - 1, at + step))
    const moved = (at + step) % length
    return moved < 0 ? moved + length : moved
  }

  // A wheel's turn in whole steps of 120 units, and what is carried over. A
  // mouse's notch is one step however large; a touchpad's small deltas add up
  // until it turns the other way.
  function wheelSteps(carried, delta) {
    const notch = Math.max(-120, Math.min(120, delta))
    const sum = carried * notch < 0 ? notch : carried + notch
    const whole = Math.trunc(sum / 120)
    return { steps: whole, remainder: sum - 120 * whole }
  }

  // <colour>, a color or its name, at <opacity>; no colour is black.
  function alpha(colour, opacity) {
    let base = Qt.rgba(0, 0, 0, 1)
    if (typeof colour === "string" && colour) base = Qt.color(colour)
    else if (colour) base = colour
    return Qt.rgba(base.r, base.g, base.b, clampAlpha(opacity))
  }

  // <colour>'s relative luminance and two colours' contrast, as WCAG has them.
  function luminance(colour) {
    const c = typeof colour === "string" ? Qt.color(colour) : colour
    const lin = v => v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4)
    return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
  }

  function contrast(a, b) {
    const la = luminance(a), lb = luminance(b)
    return (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05)
  }

  // <colour> quieter by <factor>: some of what is behind it shows through, so
  // it recedes on a light theme as on a dark one.
  function faded(colour, factor) {
    let base = Qt.rgba(0, 0, 0, 1)
    if (typeof colour === "string" && colour) base = Qt.color(colour)
    else if (colour) base = colour
    return Qt.rgba(base.r, base.g, base.b, base.a / Math.max(1, Number(factor) || 1))
  }

  // ------------------------------------------------------------ set hours
  //
  // A switch that a schedule turns on and off at set hours every day: the
  // night light's, and do-not-disturb's.

  // A time of day, "22:00", as minutes into the day; <otherwise> for
  // anything else.
  function minutesOf(text, otherwise) {
    const time = /^([01]?\d|2[0-3]):([0-5]\d)$/.exec(String(text))
    return time ? Number(time[1]) * 60 + Number(time[2]) : otherwise
  }

  // The last turn, at or before <now> (ms), of a switch that is on every day
  // from <from> to <to> (minutes into the day): { on, since }. Null with the
  // two the same, which is no hours at all.
  function lastTurn(now, from, to) {
    if (from === to) return null
    const today = new Date(now)
    let last = null
    for (const back of [1, 0]) {
      for (const turn of [{ on: true, at: from }, { on: false, at: to }]) {
        const since = new Date(today.getFullYear(), today.getMonth(), today.getDate() - back, Math.floor(turn.at / 60), turn.at % 60).getTime()
        if (since <= now && (!last || since > last.since)) last = { on: turn.on, since: since }
      }
    }
    return last
  }

  // The time (ms) of its next turn after <now>, or null.
  function nextTurn(now, from, to) {
    if (from === to) return null
    const today = new Date(now)
    let next = null
    for (const ahead of [0, 1]) {
      for (const at of [from, to]) {
        const time = new Date(today.getFullYear(), today.getMonth(), today.getDate() + ahead, Math.floor(at / 60), at % 60).getTime()
        if (time > now && (next === null || time < next)) next = time
      }
    }
    return next
  }

  // A Timer's interval to <time>, a second past it, as a long one can go off
  // early; a day at most, when the clock is looked at again.
  function intervalTo(time, now) {
    return Math.max(1000, Math.min(86400000, time - now + 1000))
  }

  // A turn as a schedule keeps it once made: by its day, as a sunset moves a
  // few minutes.
  function turnName(turn) {
    return turn ? (turn.on ? "on " : "off ") + Qt.formatDate(new Date(turn.since), "yyyy-MM-dd") : ""
  }

  // ------------------------------------------------------- text and paths

  // A file:// URL for a path.
  function fileUrl(path) {
    if (!path) return ""
    return "file://" + String(path).split("/").map(part => encodeURIComponent(part)).join("/")
  }

  // For an Image's `asynchronous`: a picture of an image provider's (image://)
  // is never loaded on Qt's image thread, as Quickshell looks its own up
  // without a lock, and an app that sends and closes them fast could crash the
  // shell.
  function loadsAsync(source) {
    return !/^\s*image:/i.test(String(source || ""))
  }

  // <text> quoted for bash.
  function shellQuote(text) {
    return "'" + String(text || "").replace(/'/g, "'\\''") + "'"
  }

  // UTF-8 text in base64, or "" for anything else. Qt.atob warns when it is
  // given a string.
  function decodeBase64(encoded) {
    const text = String(encoded || "")
    if (text === "") return ""
    try {
      const codes = []
      for (let i = 0; i < text.length; i++) codes.push(text.charCodeAt(i))
      const bytes = new Uint8Array(Qt.atob(codes))
      let escaped = ""
      for (let i = 0; i < bytes.length; i++) escaped += (bytes[i] < 16 ? "%0" : "%") + bytes[i].toString(16)
      return decodeURIComponent(escaped)
    } catch (e) {
      return ""
    }
  }

  // What a command said on stderr as it failed, for a page: its last line,
  // without the names of Nova's programs before it, as a sentence; <otherwise>
  // when it said nothing. pkexec's refusal is the page's own words (their first
  // sentence), and why.
  function failureText(said, otherwise) {
    const text = String(said || "")
    const refused = /^Error executing command as another user: (.*)$/m.exec(text)
    if (refused) {
      const why = refused[1].trim().replace(/[.!]$/, "")
      if (why === "Request dismissed") return otherwise
      const reason = why === "Not authorized" ? "the password was not accepted" : why.charAt(0).toLowerCase() + why.slice(1)
      const own = String(otherwise || "").replace(/[.!?]( .*)?$/, "")
      return own === "" ? reason.charAt(0).toUpperCase() + reason.slice(1) + "." : own + ": " + reason + "."
    }
    const nova = /^nova(-[a-z0-9-]+| [a-z]+):( |$)/
    let line = text.trim().split("\n").pop().replace(/^[a-z][a-z0-9-]*:( |$)/, "").trim()
    while (nova.test(line)) line = line.replace(nova, "").trim()
    if (line === "") return otherwise
    if (!/^[a-z][a-z0-9-]*: /.test(line)) line = line.charAt(0).toUpperCase() + line.slice(1)
    return /[.!?:]$/.test(line) ? line : line + "."
  }

  // What a status command printed: its last line as JSON ({ text, class,
  // tooltip }, as Waybar has them), else the whole of it as { text }.
  function parseModuleJson(output) {
    const all = String(output || "").trim()
    if (all === "") return {}
    const lastLine = all.substring(all.lastIndexOf("\n") + 1)
    try {
      return JSON.parse(lastLine)
    } catch (e) {
      return { text: all }
    }
  }

  // ------------------------------------------------------ a search field

  // Whether <key> edits <filter> as it would a line: Backspace, Ctrl+Backspace
  // for a word, Ctrl+U for all of it. On an empty one none does, so that a
  // panel can give the key a meaning of its own.
  function editsFilter(key, filter) {
    if (!filter || (key.modifiers & (Qt.AltModifier | Qt.MetaModifier))) return false
    if (key.key === Qt.Key_Backspace) return true
    return key.key === Qt.Key_U && key.modifiers === Qt.ControlModifier
  }

  // <filter> after an edit editsFilter said yes to.
  function editedFilter(key, filter) {
    if (key.key === Qt.Key_U) return ""
    if (!(key.modifiers & Qt.ControlModifier)) return filter.slice(0, -1)
    // The last word, and the blanks after it.
    return filter.replace(/\S*\s*$/, "")
  }

  // ------------------------------------------------------------ commands
  //
  // Both run bash as a login shell, for the profile as it is now, and neither
  // waits for it.

  // A command line, as bash parses it.
  function execDetached(commandLine) {
    Quickshell.execDetached(["bash", "-lc", commandLine])
  }

  // A command as its words, never parsed: for anything with outside data in it.
  function execArgv(words) {
    Quickshell.execDetached(["bash", "-lc", 'exec "$@"', "bash"].concat(words))
  }

  // ------------------------------------------------------------ windows

  // Whether the shell's window <title> is open on another workspace than the
  // focused one, among Hyprland.toplevels.values.
  function onAnotherWorkspace(toplevels, title, focusedId) {
    if (focusedId === undefined || focusedId === null) return false
    return Array.prototype.some.call(toplevels || [], function(toplevel) {
      if (!toplevel || toplevel.title !== title) return false
      const app = toplevel.wayland ? toplevel.wayland.appId : (toplevel.lastIpcObject || {})["class"]
      if (app !== "org.quickshell") return false
      return !!toplevel.workspace && toplevel.workspace.id !== focusedId
    })
  }

  // ----------------------------------------------------------- shell.json

  // An object read from JSON: not null, not a list.
  function isPlainObject(value) {
    if (!value || typeof value !== "object") return false
    return !Array.isArray(value)
  }

  // The bar's layout from shell.json as its readers want it: three sections,
  // each a list of copies of { id, ...settings }, without those switched off.
  function normalizeLayout(layout) {
    const sections = { left: [], center: [], right: [] }
    for (const name in sections) {
      const given = isPlainObject(layout) && Array.isArray(layout[name]) ? layout[name] : []
      for (let i = 0; i < given.length; i++) {
        const entry = given[i]
        if (typeof entry === "string") {
          sections[name].push({ id: entry })
        } else if (isPlainObject(entry) && entry.id && entry.off !== true) {
          const copy = JSON.parse(JSON.stringify(entry))
          copy.id = String(copy.id)
          sections[name].push(copy)
        }
      }
    }
    return sections
  }
}
