pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "ColorText.js" as ColorText
import "ShellToml.js" as ShellToml

// The shell's colours. The palette is the theme's colors.toml; a surface's
// colours are its section of the theme's shell.toml (rendered from
// theme/templates/shell.toml.tpl unless the theme brings its own), with
// ~/.config/nova/shell.toml over it, and the palette's where neither sets one.
//
// The theme's files are read once, at start: `nova theme` sends a new theme's
// over IPC (the background's themeTransition). The user's file is watched.
//
// Text reads at 4.5:1 or better in every theme: accent, urgent, mutedText and
// quieter() move a colour towards the text's until it does.
QtObject {
  id: colors

  readonly property string home: Quickshell.env("HOME")
  readonly property string stateHome: Quickshell.env("XDG_STATE_HOME") || home + "/.local/state"
  // The login screen runs as another user, and sets where the looks it shows are.
  readonly property string themeDir: Quickshell.env("NOVA_THEME_DIR") || stateHome + "/nova/current/theme"

  property color foreground: "#cacccc"
  property color background: "#101315"
  property color muted: "#707880"
  property color _accent: "#cacccc"
  property color _urgent: "#a55555"
  readonly property color accent: readable(_accent, background)
  readonly property color urgent: readable(_urgent, background)
  // Quiet text. Borders and marks keep plain muted.
  readonly property color mutedText: readable(muted, background)

  // Above 4.5, as a group's fill takes some of it.
  readonly property real _legible: 5.0

  // <shade> as it is where it reads on <behind>, else moved towards the
  // text's colour until it does.
  function readable(shade, behind) {
    for (let x = 0; x < 1; x += 0.05) {
      const moved = Qt.tint(shade, Qt.alpha(foreground, x))
      if (Util.contrast(moved, behind) >= _legible) return moved
    }
    return foreground
  }

  // The accent for the words under the cursor. A grey one is fainter than the
  // words beside them, which would look like the one that is switched off: the
  // text's own colour, then.
  readonly property color accentInk: accent.hsvSaturation < 0.15 && Util.contrast(accent, background) < Util.contrast(foreground, background) ? foreground : accent

  // Text in <ink> on <behind>, quieter: <alpha> of the way from <behind> to
  // <ink>, or as much more as it takes to read.
  function quieter(ink, behind, alpha) {
    const floor = Math.min(_legible, Util.contrast(ink, behind))
    for (let x = Util.clampAlpha(alpha); x < 1; x += 0.02) {
      const shade = Qt.tint(behind, Qt.alpha(ink, x))
      if (Util.contrast(shade, behind) >= floor) return shade
    }
    return Qt.alpha(ink, 1)
  }

  // The theme's hues by name, for what is told apart by colour (a calendar):
  // red, orange, yellow, green, cyan, blue and magenta, the terminal's
  // colours where the theme names no other. A theme without orange has it
  // between its red and its yellow; these until colors.toml is read, and
  // for what it leaves out.
  readonly property var defaultHues: ({ red: "#c46a6a", orange: "#c98d5e", yellow: "#c9b26a", green: "#86a86e",
    cyan: "#6aaaa8", blue: "#6f93c4", magenta: "#a681bd" })
  property var hues: defaultHues

  // A hue by its name, or the accent ("accent", or one the theme has not).
  function hue(name) {
    return hues[name] || accent
  }

  // "section.key" -> the value's text, the user's shell.toml over the
  // theme's. It is replaced, never changed in place, so that all that is
  // read from it is worked out again.
  property var shellValues: ({})
  property var _themeValues: ({})
  property var _userValues: ({})

  // ---------------------------------------------------------------- loading

  // A theme with only the sixteen terminal colours takes its background
  // from color0, its foreground from color7 and its accent from color4;
  // urgent is red or color1, whichever comes last, and muted is color8, or
  // the foreground with neither.
  function loadColors(raw) {
    const named = ShellToml.paletteNames(raw)
    for (const [role, terminal] of [["background", "color0"], ["foreground", "color7"], ["_accent", "color4"]]) {
      const value = named[role.replace("_", "")] || named[terminal]
      if (value) colors[role] = value
    }
    if (named.red) _urgent = named.red
    muted = named.muted || named.color8 || foreground
    const found = {}
    for (const [hueName, terminal] of [["red", "color1"], ["green", "color2"], ["yellow", "color3"], ["blue", "color4"], ["magenta", "color5"], ["cyan", "color6"]]) {
      const value = named[hueName] || named[terminal]
      if (value) found[hueName] = value
    }
    found.orange = named.orange || (found.red && found.yellow ? Qt.tint(found.red, Qt.alpha(found.yellow, 0.5)) : undefined)
    if (!found.orange) delete found.orange
    hues = Object.assign({}, defaultHues, found)
  }

  function loadShell(raw) {
    _themeValues = ShellToml.parse(raw)
    _mergeValues()
  }

  function _loadUserShell(raw) {
    _userValues = ShellToml.parse(raw)
    _mergeValues()
  }

  function _mergeValues() {
    shellValues = Object.assign({}, _themeValues, _userValues)
  }

  // ---------------------------------------------------------------- reading

  // The text of "section.key", "" where it is not set; a value that names
  // another key is that key's.
  function valueOf(key) {
    let text = shellValues[key] || ""
    const passed = new Set([key])
    while (shellValues[text] && !passed.has(text)) {
      passed.add(text)
      text = shellValues[text]
    }
    return text
  }

  function alphaOf(section, key, otherwise) {
    const n = parseFloat(shellValues[section + "." + key])
    return isFinite(n) ? Util.clampAlpha(n) : otherwise
  }

  // A word as a colour: a palette role, "transparent", or one as ColorText
  // reads it; any other word is <fallback>.
  function named(word, fallback) {
    const role = word.toLowerCase()
    if (role === "text") return foreground
    if (["foreground", "background", "accent", "urgent", "muted"].includes(role)) return colors[role]
    if (role === "transparent") return Qt.rgba(0, 0, 0, 0)
    const read = ColorText.read(word, 1)
    if (typeof read !== "string") return read
    return typeof fallback === "string" ? Qt.color(fallback) : fallback
  }

  // "section.key" as one colour (a gradient's first), at the opacity of its
  // <key>-alpha, or of <alphaKey>, else at <alpha>.
  function paint(section, key, fallback, alpha, alphaKey) {
    const word = ShellToml.firstColor(valueOf(section + "." + key))
    return Util.alpha(word ? named(word, fallback) : fallback, alphaOf(section, alphaKey || key + "-alpha", alpha))
  }

  function ink(section, key, fallback) { return paint(section, key, fallback, 1) }

  // ---------------------------------------------------------------- surfaces

  // A surface's background and text from its section; each adds the rest of
  // its colours.
  component Surface: QtObject {
    required property string section
    property color background: colors.paint(section, "background", colors.background, 1.0)
    property color text: colors.ink(section, "text", colors.foreground)
  }

  readonly property QtObject bar: Surface {
    section: "bar"
    property color active: colors.ink("bar", "active", colors.urgent)
  }

  readonly property QtObject popups: Surface {
    section: "popups"
    property color border: colors.paint("popups", "border", colors.accent, 1.0)
  }

  readonly property QtObject tooltip: Surface {
    section: "tooltip"
    property color border: colors.paint("tooltip", "border", colors.accent, 1.0)
  }

  readonly property QtObject notifications: Surface {
    section: "notifications"
    property color border: colors.paint("notifications", "border", colors.accent, 1.0)
  }

  readonly property QtObject menu: Surface {
    section: "menu"
    property color border: colors.paint("menu", "border", colors.accent, 1.0)
    property color scrim: colors.paint("menu", "scrim", colors.background, 0.5)
    property color selectedBackground: colors.paint("menu", "selected-background", colors.foreground, 0.08)
    property color selectedText: colors.ink("menu", "selected-text", colors.accentInk)
    property color selectedBorder: colors.paint("menu", "selected-border", colors.foreground, 0.0)
  }

  // The polkit card's borders, and the lock's, share one border-alpha: only
  // one of them shows at a time.
  readonly property QtObject polkit: Surface {
    section: "polkit"
    property color textError: colors.ink("polkit", "text-error", colors.urgent)
    property color border: colors.paint("polkit", "border", colors.accent, 1.0)
    property color borderError: colors.paint("polkit", "border-error", colors.urgent, 1.0, "border-alpha")
    property color accent: colors.ink("polkit", "accent", colors.accent)
    property color scrim: colors.paint("polkit", "scrim", colors.background, 0.5)
  }

  readonly property QtObject lock: Surface {
    section: "lock"
    background: colors.paint("lock", "background", colors.background, 0.8)
    property color placeholder: colors.paint("lock", "placeholder", colors.foreground, 0.66)
    property color textError: colors.ink("lock", "text-error", colors.urgent)
    property color borderActive: colors.paint("lock", "border-active", colors.accent, 1.0, "border-alpha")
    property color borderError: colors.paint("lock", "border-error", colors.urgent, 1.0, "border-alpha")
    property color selection: colors.paint("lock", "selection", colors.accent, 0.35)
  }

  // The image picker has no card: its scrim is the wash over the whole
  // screen.
  readonly property QtObject imagePicker: Surface {
    section: "image-picker"
    property color scrim: colors.paint("image-picker", "scrim", colors.background, 0.5)
    property color selectedBorder: colors.paint("image-picker", "selected-border", colors.accent, 1.0)
    property color unselectedBorder: colors.paint("image-picker", "unselected-border", colors.foreground, 0.28)
  }

  // ---------------------------------------------------------------- files

  property FileView _colorsFile: FileView {
    path: colors.themeDir + "/colors.toml"
    watchChanges: false
    printErrors: false
    onLoaded: colors.loadColors(text())
  }

  property FileView _themeShellFile: FileView {
    path: colors.themeDir + "/shell.toml"
    watchChanges: false
    printErrors: false
    onLoaded: colors.loadShell(text())
    onLoadFailed: colors.loadShell("")
  }

  // Where `nova display text size` writes [font] base-size, so it takes
  // effect at once. On a change, text() still holds what was read before:
  // the file is read again, and loaded hands it over.
  property FileView _userShellFile: WatchedFile {
    path: colors.home + "/.config/nova/shell.toml"
    onLoaded: colors._loadUserShell(text())
    onLoadFailed: colors._loadUserShell("")
  }
}
