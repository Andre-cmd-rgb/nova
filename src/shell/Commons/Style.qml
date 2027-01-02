pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.Commons as Commons

// The shell's look but for its colours: type, spacing, corners, the states of
// a control, and motion. Everything in the shell takes them from here.
//
// The font is shell.toml's [font] family, and the size of text its base-size
// (`nova display text size`): all the rest grows with it. The corners, the gap to the
// screen's edge, and whether things move at all are Hyprland's.
QtObject {
  id: style

  // ---------------------------------------------------------------- Hyprland

  property int cornerRadius: 8
  // Half of Hyprland's outer gap, which is made for windows: the whole of it
  // would put a panel too far from the bar.
  property int gapsOut: 5
  property bool _still: false

  function refresh() {
    if (_asking.running) _asking.again = true
    else _asking.running = true
  }

  // Kept for the background, which calls it after a theme: Hyprland's own
  // word that it has read its files again does the work.
  function scheduleRefresh() { refresh() }

  function _take(answers) {
    for (const text of answers.match(/\{[^{}]*\}/g) || []) {
      let option
      try { option = JSON.parse(text) } catch (e) { continue }
      const value = option.css !== undefined ? parseFloat(option.css) : Number(option.int ?? option.bool)
      if (!(value >= 0)) continue
      if (/rounding$/.test(option.option)) cornerRadius = value
      else if (/gaps_out$/.test(option.option)) gapsOut = Math.round(value / 2)
      else if (/animations.enabled$/.test(option.option)) _still = value === 0
    }
  }

  property Process _asking: Process {
    property bool again: false
    command: ["hyprctl", "-j", "--batch", "getoption decoration:rounding;getoption general:gaps_out;getoption animations:enabled"]
    stdout: StdioCollector { onStreamFinished: style._take(text) }
    onExited: if (again) { again = false; Qt.callLater(style.refresh) }
  }

  property Connections _reloads: Connections {
    target: Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") ? Hyprland : null
    function onRawEvent(event) { if (event.name === "configreloaded") style.refresh() }
  }

  Component.onCompleted: refresh()

  // ---------------------------------------------------------------- type

  readonly property int fontBaseSize: Math.max(1, parseInt(Commons.Color.shellValues["font.base-size"], 10) || 12)
  readonly property real fontScale: fontBaseSize / 12

  function _type(px) { return Math.max(1, Math.round(px * fontScale)) }

  readonly property QtObject font: QtObject {
    // `nova font set` writes it there; fontconfig, which everything else asks
    // for "monospace", is read only once, at the start, and answers by the
    // language: in Arabic, a font with other spaces and digits.
    readonly property string family: Commons.Color.shellValues["font.family"] || "JetBrainsMono Nerd Font"
    readonly property string menuFamily: family
    // Of everything that is read: a page, a panel, a button. <family> is the
    // bar's, the menu's and the icons'.
    readonly property string words: "Inter Variable"
    readonly property int baseSize: style.fontBaseSize

    readonly property int caption: style._type(11)
    readonly property int bodySmall: style._type(12)
    readonly property int body: style._type(13)
    readonly property int subtitle: style._type(14)
    readonly property int title: style._type(14)
    readonly property int heading: style._type(16)
    readonly property int display: style._type(24)
    readonly property int displayLarge: style._type(28)
    // The one large figure of a panel, and a glyph beside it.
    readonly property int hero: style._type(52)
    readonly property int heroGlyph: style._type(48)

    readonly property int icon: title
    readonly property int iconLarge: style._type(18)

    // Between the letters of small capitals ("BLUETOOTH").
    readonly property real capsSpacing: style.fontScale
  }

  // ---------------------------------------------------------------- spacing
  //
  // On a grid of 4 px. space(px) is for a size of a component's own.

  readonly property real spaceScale: fontScale

  function spaceReal(px) {
    const n = Number(px)
    return n > 0 ? n * spaceScale : 0
  }

  // Never rounded down to nothing.
  function space(px) {
    const n = spaceReal(px)
    return n > 0 ? Math.max(1, Math.round(n)) : 0
  }

  // A height of text and what is round it, up to the grid: an edge that comes
  // after it is on a whole pixel at 1.25, 1.5 and 2, and so is drawn sharp.
  function onGrid(px) { return 4 * Math.ceil(px / 4 - 0.01) }
  // <px> at the nearest whole pixel of a screen with <ratio> of them to one.
  function onPixel(px, ratio) { return Math.round(px * ratio) / ratio }
  // Qt moves each corner of a letter to the nearest pixel by itself. In a text
  // just between two, as many are at 125% and 150%, some go up and some down,
  // and the letter loses a row: an H its bar. So every window moves what it
  // holds by this, which is too little to see.
  readonly property real nudge: 1 / 128

  function barSize(px) { return space(px) }

  readonly property QtObject spacing: QtObject {
    readonly property int hairline: style.space(1)
    readonly property int xxs: style.space(2)
    readonly property int xs: style.space(4)
    readonly property int sm: style.space(4)
    readonly property int md: style.space(8)
    readonly property int lg: style.space(12)
    readonly property int xl: style.space(16)
    readonly property int huge: style.space(24)

    // A button, a field, a dropdown: one height for all of them.
    readonly property int controlHeight: style.space(28)
    readonly property int controlPaddingX: style.space(12)
    readonly property int controlPaddingY: style.space(6)
    readonly property int inputPaddingY: style.space(6)
    readonly property int controlGap: style.space(8)
    readonly property int dropdownWidth: style.space(240)
    readonly property int popupRowHeight: style.space(28)

    // A row of a list, and one of a section's settings.
    readonly property int rowHeight: style.space(32)
    readonly property int settingHeight: style.space(44)
    readonly property int rowGap: style.space(8)
    readonly property int rowPaddingX: style.space(16)
    readonly property int labelGap: style.space(4)

    readonly property int panelGap: style.space(16)
    // A bar panel's card, and a notification.
    readonly property int panelWidth: style.space(380)
    readonly property int panelPadding: style.space(16)
    readonly property int popupPadding: style.space(16)
    readonly property int sheetWidth: style.space(440)
    readonly property int sheetPadding: style.space(24)

    // The pill above the bottom of the screen.
    readonly property int pillPadding: style.space(12)
    readonly property int pillRowHeight: style.space(20)
    readonly property int pillGap: style.space(8)
    // A line that shows a share: a progress line, a slider's.
    readonly property int trackHeight: style.space(4)
  }

  // Whole pixels at 1.25, 1.5 and 2, so that the bar's edge is sharp.
  readonly property QtObject bar: QtObject {
    readonly property int sizeHorizontal: style.space(28)
    readonly property int iconSlot: style.space(28)
    readonly property int iconCanvas: style.space(16)
    readonly property int iconFont: style.space(14)
    readonly property int statusSlot: style.space(20)
  }

  // ---------------------------------------------------------------- edges

  readonly property int normalBorderWidth: 1
  // Round what floats over the desktop: a panel, the menu, a notification.
  readonly property int surfaceBorderWidth: Math.max(1, space(2))
  // Round a chosen tile: a theme's swatch, a display.
  readonly property int chosenBorderWidth: Math.max(2, space(2))
  readonly property int focusBorderWidth: Math.max(2, space(2))
  // Something small inside a surface: an event, a chip. Square where the
  // windows are.
  // Round a group of rows, which holds rounded things itself.
  readonly property int groupRadius: cornerRadius > 0 ? cornerRadius + space(2) : 0
  readonly property int smallRadius: cornerRadius > 0 ? space(4) : 0

  // ---------------------------------------------------------------- motion
  //
  // In ms. With Hyprland's animations off nothing moves: every length is 0
  // but beat's, which goes round and would spin; what goes round asks
  // <reduced> and stays still.

  readonly property QtObject motion: QtObject {
    readonly property bool reduced: style._still
    // What keeps up with the hand or with a live reading.
    readonly property int follow: reduced ? 0 : 90
    // A control answering, a level sliding to its new value.
    readonly property int quick: reduced ? 0 : 130
    // Something opening, and the same leaving.
    readonly property int enter: reduced ? 0 : 200
    readonly property int leave: reduced ? 0 : 130
    readonly property int pop: enter
    // The whole screen's look: the bar's shade, the background.
    readonly property int fade: reduced ? 0 : 320
    // One round of what goes on and on.
    readonly property int beat: 900
  }

  // ---------------------------------------------------------------- controls
  //
  // A control's states: normal, hover-cursor (under the pointer or a panel's
  // cursor), selected, focus (the keyboard's), pressed. A state is a share of
  // the control's own ink over what it is on; Border has the edges.

  readonly property var _fills: ({ "group": 0.045, "normal": 0.08, "hover-cursor": 0.13, "focus": 0.08, "selected": 0.18, "pressed": 0.22 })

  function fill(state, ink) {
    return Util.alpha(ink || Commons.Color.foreground, _fills[state] ?? 0)
  }

  function normalFillFor(ink) { return fill("normal", ink) }
  function hoverFillFor(ink) { return fill("hover-cursor", ink) }
  function focusFillFor(ink) { return fill("focus", ink) }
  function selectedFillFor(ink) { return fill("selected", ink) }
  function pressedFillFor(ink) { return fill("pressed", ink) }
  function hoverStateColor(ink) { return ink || Commons.Color.foreground }
  function normalBorderFor(ink) { return Border.edge("normal", ink) }

  readonly property color hoverFill: hoverFillFor(Commons.Color.foreground)
  readonly property color selectedFill: selectedFillFor(Commons.Color.foreground)
  // Under text that is selected, in every field.
  readonly property color selectionFill: Util.alpha(Commons.Color.accent, 0.35)
  // What is off, muted or busy for now.
  readonly property real disabledOpacity: 0.5
}
