import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Calculator.js" as Calculator
import "Keypad.js" as Keypad
import "../../Commons/ClockFormat.js" as ClockFormat

// Calculator: the sum as it is typed, its answer under it, and the keys, in a
// window of any size; the scientific keys beside them, and the sums worked
// out before. Plain arithmetic is worked out here, the rest by qalc, as the
// menu's sums are (Calculator.js, Qalc.qml); Keypad.js is what each key does.
//
// `expression` is a sum to start with:
//   nova-shell shell summon nova.calculator '{"expression":"5 km in miles"}'
Item {
  id: root

  // Injected by nova-shell.
  property var shell: null
  property var manifest: null

  readonly property string pluginId: "nova.calculator"
  property bool closingFromHost: false

  // ---- what calculator.json keeps -----------------------------------------

  property string mode: "basic"
  property string angle: "deg"
  property bool showsHistory: false
  property var history: []

  // ---- the display --------------------------------------------------------

  // What is typed (Keypad.js), and whether 2nd is on.
  property var calc: Keypad.blank()
  property bool second: false
  // The answers, by the sum as qalc reads it, for this opening and this
  // angle; those of qalc's sums before freshFrom were for another angle.
  property var answers: ({})
  property int freshFrom: 0
  // The answer shown under the sum, kept while the next is worked out so
  // that it does not blink at each key.
  property var preview: null
  // The sum = was pressed on, while its answer comes; whether it had none.
  property string awaited: ""
  property bool failed: false
  // The key the keyboard pressed last, lit a moment as if clicked.
  property string flashed: ""
  // Where in the history Up and Down have walked, and what was typed before.
  property int walked: -1
  property var resting: null

  readonly property bool previewShown: !calc.done && !failed && preview !== null && !Keypad.same(calc.typed, preview.label)

  // What the answer rests on besides the sum: the angle's unit, or the day of
  // the rates it was worked out at.
  readonly property string note: {
    var sum = calc.done ? calc.previous : calc.typed
    if (Keypad.angled(sum)) return angle === "deg" ? "Deg" : "Rad"
    if (!Calculator.money(sum) || !answers[qalcForm(calc.done ? sum : Keypad.ready(sum))]) return ""
    var day = new Date(calculator.ratesDay + "T12:00:00")
    return isNaN(day) ? "" : "Rates of " + ClockFormat.dayOf(day, "d MMM")
  }

  // ---- sizes --------------------------------------------------------------

  readonly property int pad: Style.space(14)
  readonly property int gap: Style.space(8)
  readonly property int headerHeight: Style.space(32)
  readonly property int historyWidth: Style.space(240)
  readonly property int cols: mode === "scientific" ? 7 : 4

  // The size it opens at, as far as the screen has room.
  readonly property size natural: Qt.size(
    Math.min(screenRoom.width, (showsHistory ? historyWidth : 0) + 2 * pad + keysAcross(Style.space(58))),
    Math.min(screenRoom.height, 2 * pad + headerHeight + Style.space(116) + gap + 6 * Style.space(46) + 5 * gap))
  property size screenRoom: Qt.size(Style.space(960), Style.space(640))

  // The history beside the keys where there is room for both, over them
  // otherwise.
  readonly property bool beside: showsHistory && surface.width >= historyWidth + 2 * pad + keysAcross(Style.space(44))
  readonly property int mainWidth: surface.width - (beside ? historyWidth : 0)
  readonly property int roomHigh: surface.height - 2 * pad - headerHeight - gap

  // The keys fill the window up to a size that still suits a finger or a
  // pointer; the display has the rest, as far as it can use it.
  readonly property int displayHeight: Math.floor(Math.max(Style.space(80), Math.min(Style.space(240), roomHigh * 0.27)))
  readonly property int keyWidth: Math.floor(Math.min(Style.space(128), (mainWidth - 2 * pad - (cols - 1) * gap) / cols))
  readonly property int keyHeight: Math.floor(Math.max(Style.space(20), Math.min(Style.space(96), keyWidth * 1.1, (roomHigh - displayHeight - 5 * gap) / 6)))
  readonly property int keysHeight: 6 * keyHeight + 5 * gap
  readonly property real keyScale: Math.max(0.8, Math.min(1.8, keyWidth / Style.space(58), keyHeight / Style.space(46)))
  readonly property real displayScale: Math.max(0.8, Math.min(1.8, displayHeight / Style.space(116)))

  function keysAcross(width) {
    return cols * width + (cols - 1) * gap
  }

  // ---- lifecycle ----------------------------------------------------------

  function open(payloadJson) {
    closingFromHost = false
    var payload = {}
    try {
      payload = JSON.parse(String(payloadJson || "{}")) || {}
    } catch (e) {
      // An unparseable payload asks for nothing.
    }
    var asked = Keypad.tidy(payload.expression)
    if (asked) {
      second = false
      calc = Keypad.pasted(Keypad.blank(), asked)
    }
    // Open already, on another workspace: a window is shown on the workspace
    // it is opened on, so it is closed and opened anew on this one.
    if (window.visible && elsewhere()) close()
    if (!window.visible) {
      measureScreen()
      window.fixed = true
    }
    window.visible = true
    Qt.callLater(focusKeys)
  }

  function elsewhere() {
    // Asked only where there is a Hyprland: without one, Quickshell warns.
    if (!Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE")) return false
    var focused = Hyprland.focusedWorkspace
    return focused !== null && Util.onAnotherWorkspace(Hyprland.toplevels.values, window.title, focused.id)
  }

  function measureScreen() {
    var name = Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") && Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : ""
    var screen = Array.from(Quickshell.screens).filter(function (s) { return s.name === name })[0]
    if (screen) screenRoom = Qt.size(screen.width - Style.space(48), screen.height - Style.space(80))
  }

  function close() {
    closingFromHost = true
    window.visible = false
    closingFromHost = false
  }

  function requestClose() {
    if (shell && typeof shell.hide === "function") shell.hide(root.pluginId)
    else window.visible = false
  }

  function focusKeys() {
    display.forceActiveFocus()
  }

  // ---- the keys -----------------------------------------------------------

  // A key clicked or typed: = and the switches are the window's, the rest
  // Keypad's.
  function tap(id) {
    flashed = id
    flash.restart()
    if (id === "=") equals()
    else if (id === "2nd") second = !second
    else if (id === "angle") turnAngle()
    else calc = Keypad.press(calc, second && Keypad.SECOND[id] ? Keypad.SECOND[id] : id)
  }

  function label(key) {
    if (key.id === "C") return Keypad.clearsEntry(calc) ? "C" : "AC"
    if (key.id === "angle") return angle === "deg" ? "Deg" : "Rad"
    return second && key.second ? key.second : key.label
  }

  // Esc clears the display, and closes the window once there is nothing to
  // clear.
  function dismiss() {
    flashed = "C"
    flash.restart()
    if (calc.typed !== "" || calc.previous !== "") calc = Keypad.blank()
    else requestClose()
  }

  // A key of the keyboard; false for one that does nothing here. What no key
  // of the window stands for, as a unit's letters, is typed as it is.
  function press(event) {
    var control = (event.modifiers & Qt.ControlModifier) !== 0
    if (control && event.key === Qt.Key_C) copy()
    else if (control && event.key === Qt.Key_V) paste()
    else if (event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) return false
    else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.text === "=") tap("=")
    else if (event.key === Qt.Key_Escape) {
      focusKeys()
      dismiss() // last, as the window may be gone after it
      return true
    } else if (event.key === Qt.Key_Backspace) tap("⌫")
    else if (event.key === Qt.Key_Delete) tap("C")
    else if (event.key === Qt.Key_Up) walk(1)
    else if (event.key === Qt.Key_Down) walk(-1)
    else {
      var id = Keypad.keyFor(event.text, (event.modifiers & Qt.KeypadModifier) !== 0)
      if (id) tap(id)
      else if (/^[^\x00-\x1f\x7f]+$/.test(event.text)) calc = Keypad.written(calc, event.text)
      else return false
    }
    // Typed while a button had the focus: Return is = again.
    focusKeys()
    return true
  }

  function turnAngle() {
    angle = angle === "deg" ? "rad" : "deg"
    answers = ({})
    freshFrom = calculator.round + 1
    save()
    refresh()
  }

  onCalcChanged: {
    failed = false
    awaited = ""
    walked = -1
    refresh()
  }

  // ---- qalc ---------------------------------------------------------------

  function qalcForm(text) {
    return Calculator.qalcForm(Calculator.written(text))
  }

  // The answer under the sum: none for a number alone, which is its own,
  // and for an answer; else the sum's, at once when it is known.
  function refresh() {
    var wanted = calc.done ? "" : Keypad.ready(calc.typed)
    if (!wanted || Keypad.plain(wanted)) {
      preview = null
      return
    }
    var sum = qalcForm(wanted)
    if (known(sum)) preview = answers[sum]
    else calculator.ask(sum)
  }

  // Whether the answer to <sum> is known: given before, or plain
  // arithmetic, worked out here (Calculator.quick) as qalc would.
  function known(sum) {
    if (answers.hasOwnProperty(sum)) return true
    var found = Calculator.quick(sum)
    if (found === undefined) return false
    learn(sum, found)
    return true
  }

  function learn(sum, found) {
    var next = Object.assign({}, answers)
    next[sum] = found
    answers = next
  }

  // = works the sum out, waiting for qalc if it has not answered yet; a
  // number alone is its own answer, and goes into no history.
  function equals() {
    var sum = Keypad.toWorkOut(calc)
    if (!sum) return
    if (Keypad.plain(sum)) {
      if (!calc.done) calc = { typed: sum, previous: "", done: true }
      return
    }
    var form = qalcForm(sum)
    awaited = sum
    if (known(form)) finish()
    else calculator.ask(form)
  }

  function finish() {
    var sum = awaited
    var found = answers[qalcForm(sum)]
    awaited = ""
    if (!found) {
      failed = true
      return
    }
    if (!Keypad.same(sum, found.label)) {
      history = Keypad.added(history, { expression: sum, result: found.label })
      save()
    }
    calc = { typed: found.label, previous: sum, done: true }
  }

  function answered(sum, found, round) {
    if (round < freshFrom) return
    learn(sum, found)
    var wanted = calc.done ? "" : Keypad.ready(calc.typed)
    if (wanted && !Keypad.plain(wanted) && qalcForm(wanted) === sum) preview = found
    if (awaited && qalcForm(awaited) === sum) finish()
  }

  Qalc {
    id: calculator
    active: window.visible
    settings: ["angle " + root.angle]
    onAnswered: (sum, found, round) => root.answered(sum, found, round)
  }

  // ---- the clipboard ------------------------------------------------------

  // Ctrl+C copies the answer, with a plain minus: the one = gave, the one
  // shown under the sum, or the number typed.
  function copy() {
    var text = calc.done ? calc.typed : previewShown ? preview.copy : Keypad.ready(calc.typed)
    if (text) Util.execArgv(["wl-copy", "--", text.replace(/−/g, "-")])
  }

  // Ctrl+V types what was copied, after the sum.
  function paste() {
    if (!pasting.running) pasting.running = true
  }

  Process {
    id: pasting
    command: ["wl-paste", "--no-newline", "--type", "text"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.calc = Keypad.pasted(root.calc, text)
    }
  }

  // ---- history and the rest kept ------------------------------------------

  function recall(entry) {
    calc = Keypad.recalled(calc, entry)
    if (showsHistory && !beside) toggleHistory()
    focusKeys()
  }

  // Up brings back the sum before, Down the one after, and at last what was
  // typed.
  function walk(step) {
    var to = Math.max(-1, Math.min(history.length - 1, walked + step))
    if (to === walked) return
    if (walked < 0) resting = calc
    calc = to < 0 ? resting : Keypad.recalled(Keypad.blank(), history[to])
    walked = to
  }

  function toggleHistory() {
    showsHistory = !showsHistory
    save()
    focusKeys()
  }

  function forget() {
    history = []
    walked = -1
    save()
    focusKeys()
  }

  function read(text) {
    var kept = {}
    try {
      kept = JSON.parse(text) || {}
    } catch (e) {
      // A file that is not JSON keeps nothing.
    }
    mode = kept.mode === "scientific" ? "scientific" : "basic"
    angle = kept.angle === "rad" ? "rad" : "deg"
    showsHistory = kept.showHistory === true
    history = Keypad.historyFrom(kept.history)
  }

  function save() {
    keptFile.setText(JSON.stringify({ mode: mode, angle: angle, showHistory: showsHistory, history: history }, null, 2) + "\n")
  }

  // The folder it goes in, which a new account may not have yet.
  Process {
    running: true
    command: ["mkdir", "-p", Commons.Color.stateHome + "/nova"]
  }

  // Read as the window is made, before it opens at the size its keys take.
  FileView {
    id: keptFile
    path: Commons.Color.stateHome + "/nova/calculator.json"
    blockLoading: true
    blockWrites: true
    atomicWrites: true
    printErrors: false
  }

  Component.onCompleted: read(keptFile.text())

  Timer {
    id: flash
    interval: Style.motion.quick
    onTriggered: root.flashed = ""
  }

  // ---- window -------------------------------------------------------------

  component Words: Text {
    width: display.width
    horizontalAlignment: Text.AlignRight
    color: Commons.Color.mutedText
    font.family: Style.font.family
    elide: Text.ElideLeft
    textFormat: Text.PlainText
  }

  // Keypad's keys, from the column <from>.
  component KeyGrid: Repeater {
    id: grid
    property int from: 0
    property bool science: false

    delegate: Key {
      id: key
      required property var modelData
      readonly property int across: modelData.cols || 1
      readonly property int down: modelData.rows || 1

      x: (grid.from + modelData.col) * (root.keyWidth + root.gap)
      y: modelData.row * (root.keyHeight + root.gap)
      width: across * root.keyWidth + (across - 1) * root.gap
      height: down * root.keyHeight + (down - 1) * root.gap
      label: root.label(modelData)
      name: modelData.id === "angle" ? "Angles in " + (root.angle === "deg" ? "degrees" : "radians") : Keypad.NAMES[modelData.id] || label
      kind: modelData.kind
      lit: modelData.id === "2nd" && root.second
      flashed: root.flashed === modelData.id
      fontSize: Math.round(root.keyScale * (grid.science ? Style.font.subtitle : Style.font.heading * (kind === "function" ? 1.1 : 1.3)))
      // The one key with nothing to type for it.
      tabStop: modelData.id === "angle"
      onClicked: {
        root.tap(modelData.id)
        root.focusKeys()
      }
    }
  }

  FloatingWindow {
    id: window
    title: "Calculator"
    visible: false
    color: Commons.Color.background
    implicitWidth: root.natural.width
    implicitHeight: root.natural.height

    // The compositor gives a window that floats a new size only when its
    // least and most are that size: they are as it opens, and for a moment as
    // the scientific keys or the history come or go, unless it was resized.
    property bool fixed: true
    property size taken: Qt.size(0, 0)
    readonly property size least: Qt.size(Math.min(root.natural.width, 2 * root.pad + Math.max(Style.space(240), root.keysAcross(Style.space(36)))),
      Math.min(root.natural.height, Style.space(380)))
    minimumSize: fixed ? root.natural : least
    maximumSize: fixed ? root.natural : Qt.size(0xffffff, 0xffffff)

    onVisibleChanged: {
      if (visible) return
      if (!root.closingFromHost && root.shell && typeof root.shell.hide === "function") root.shell.hide(root.pluginId)
    }

    Connections {
      target: root
      function onNaturalChanged() {
        if (window.width === window.taken.width && window.height === window.taken.height) window.fixed = true
        window.taken = root.natural
      }
    }

    Timer {
      interval: Style.motion.fade
      running: window.fixed && window.visible
      onTriggered: {
        window.taken = Qt.size(window.width, window.height)
        window.fixed = false
      }
    }

    FocusScope {
      id: surface
      anchors.fill: parent
      focus: true

      Keys.onPressed: function (event) { event.accepted = root.press(event) }

      // ---- the top --------------------------------------------------------
      Item {
        id: main
        x: surface.width - width
        width: root.mainWidth
        height: surface.height

        Button {
          id: historyButton
          x: root.pad
          y: modes.y
          height: modes.height
          iconText: "󰋚"
          bordered: true
          selected: root.showsHistory
          tabStop: true
          tooltipText: "History"
          Accessible.role: Accessible.Button
          Accessible.name: "History"
          onClicked: root.toggleHistory()
        }

        ButtonGroup {
          id: modes
          name: "Mode"
          x: parent.width - width - root.pad
          y: root.pad + Math.round((root.headerHeight - height) / 2)
          options: [{ value: "basic", label: "Basic" }, { value: "scientific", label: "Scientific" }]
          value: root.mode
          onChanged: function (value) {
            root.mode = value
            root.save()
          }
        }

        // ---- the display and the keys, in the middle of what is left ------
        Item {
          id: content
          width: root.keysAcross(root.keyWidth)
          height: root.displayHeight + root.gap + root.keysHeight
          x: Math.floor((parent.width - width) / 2)
          y: root.pad + root.headerHeight + Math.floor((root.roomHigh + root.gap - height) / 2)

          Item {
            id: display
            width: parent.width
            height: root.displayHeight
            focus: true

            readonly property int bigSize: Math.round(Style.font.displayLarge * 1.55 * root.displayScale)
            readonly property string shown: root.calc.typed === "" ? "0" : root.calc.typed
            // The brackets not closed yet, which show closed, fainter.
            readonly property string closing: ")".repeat(Keypad.opens(root.calc.typed))

            Accessible.role: Accessible.StaticText
            Accessible.name: shown + (answer.text ? ", " + answer.text : "")

            Words {
              id: note
              y: Style.space(4)
              horizontalAlignment: Text.AlignLeft
              text: root.note
              font.pixelSize: Style.font.caption
            }

            // The sum = worked out, over its answer.
            Words {
              id: before
              anchors.bottom: big.top
              visible: y >= note.y + note.height || root.note === ""
              text: root.calc.done && root.calc.previous ? root.calc.previous + " =" : ""
              font.pixelSize: Style.font.subtitle
            }

            // The sum, as large as fits, and past that its end.
            Item {
              id: big
              anchors.bottom: answer.top
              width: parent.width
              height: Math.round(display.bigSize * 1.3)
              clip: true

              TextMetrics {
                id: measure
                font.family: Style.font.family
                font.pixelSize: display.bigSize
                text: display.shown + display.closing
              }

              Text {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                text: display.shown.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
                  + (display.closing ? "<font color=\"" + Commons.Color.mutedText + "\">" + display.closing + "</font>" : "")
                color: Commons.Color.foreground
                font.family: Style.font.family
                font.pixelSize: measure.advanceWidth > big.width
                  ? Math.max(Style.font.heading, Math.floor(display.bigSize * big.width / measure.advanceWidth)) : display.bigSize
                textFormat: Text.StyledText
              }
            }

            // The answer while typing, or Error when = found none.
            Words {
              id: answer
              anchors.bottom: parent.bottom
              height: Math.round(font.pixelSize * 1.3)
              verticalAlignment: Text.AlignVCenter
              text: root.failed ? "Error" : root.previewShown ? root.preview.label : ""
              color: root.failed ? Commons.Color.urgent : Commons.Color.mutedText
              font.pixelSize: Math.round(Style.font.heading * 1.25 * Math.min(1.4, root.displayScale))
            }
          }

          // The scientific keys at the left, the basic ones at the right.
          Item {
            id: keypad
            anchors.top: display.bottom
            anchors.topMargin: root.gap
            width: parent.width
            height: root.keysHeight
            visible: !root.showsHistory || root.beside

            KeyGrid {
              model: root.mode === "scientific" ? Keypad.SCIENTIFIC : []
              science: true
            }
            KeyGrid {
              model: Keypad.BASIC
              from: root.cols - 4
            }
          }
        }
      }

      // ---- the history ----------------------------------------------------
      Rectangle {
        visible: root.showsHistory
        x: root.beside ? 0 : content.x
        y: root.beside ? 0 : content.y + keypad.y
        width: root.beside ? root.historyWidth : content.width
        height: root.beside ? parent.height : keypad.height
        radius: root.beside ? 0 : Style.cornerRadius
        color: Util.alpha(Commons.Color.foreground, 0.03)

        History {
          anchors.fill: parent
          calculator: root
        }

        Rectangle {
          visible: root.beside
          anchors.right: parent.right
          width: Style.spacing.hairline
          height: parent.height
          color: Qt.alpha(Commons.Color.foreground, 0.1)
        }
      }
    }
  }
}
