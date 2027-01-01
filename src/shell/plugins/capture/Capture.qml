import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Pick.js" as Pick

// Picking on the screen, for a screenshot, a recording or text to copy: every
// screen stands still the moment PRINT goes down, the rest dimmed, and a
// window, a screen or a region drawn on it is taken. Tools.qml, at the bottom
// of the screen in focus, chooses what for; the command that does it is run
// with what was picked. Kept loaded, so that it is there at once.
//
// The still stays, bare, until the command says it has the picture
// ("taken"), so that what is saved is what was seen. Corner.qml then shows it
// in the corner.
//
//   nova-shell nova.capture pick "<purpose> [sound] [microphone]"
//   nova-shell nova.capture show <still> <file>   what was saved, and a copy
//                                                 of it only Nova can write
//   nova-shell nova.capture markup                the last one, to mark up
Item {
  id: capture

  property var shell: null
  property var manifest: null

  // "", "picking", or "taken" while the still is held for a command.
  property string phase: ""
  readonly property bool opened: phase !== ""
  // "screenshot", "record" or "text".
  property string purpose: "screenshot"
  property bool sound: false
  property bool microphone: false
  // What is installed, and whether a recording runs: looked for at each pick.
  property var can: ({ record: true, text: true, recording: false })
  readonly property bool able: purpose === "record" ? can.record && !can.recording : purpose !== "text" || can.text

  property var windows: []
  // Whether the windows are known yet, and a click made before they were.
  property bool known: false
  property bool clicked: false
  property var highlight: null
  property var selection: null
  // Where a drag began, and the pointer, across every screen; the pointer is
  // null until it is seen.
  property var from: null
  property var pointer: null
  // SPACE held: the region is moved, not sized.
  property bool carrying: false

  // The shot in the corner, and the last one, for its key.
  property var shot: null
  property var last: null

  // A screen's own pixels to one of Hyprland's, by its name, as its still says.
  property var ratios: ({})
  readonly property var screens: Array.prototype.map.call(Quickshell.screens, s => ({
    name: s.name, x: s.x, y: s.y, w: s.width, h: s.height, ratio: ratios[s.name] || 1
  }))
  readonly property string focusedName: Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : screens.length ? screens[0].name : ""
  readonly property var focused: screens.find(s => s.name === focusedName) || screens[0]

  // ---- asked --------------------------------------------------------------

  IpcHandler {
    target: "nova.capture"

    function pick(words: string): void { capture.ask(words) }
    function show(still: string, file: string): void { capture.show(still, file) }
    function markup(): void { capture.markup() }
  }

  GlobalShortcut {
    appid: "nova"
    name: "screenshot"
    description: "Screenshot"
    onPressed: capture.opened ? capture.end() : capture.ask("screenshot")
  }

  GlobalShortcut {
    appid: "nova"
    name: "screenshot-markup"
    description: "Mark up the last screenshot"
    onPressed: capture.markup()
  }

  function ask(words) {
    const asked = words.split(" ")
    purpose = asked[0] === "record" || asked[0] === "text" ? asked[0] : "screenshot"
    if (asked.length > 1) {
      sound = asked.includes("sound")
      microphone = asked.includes("microphone")
    }
    if (phase === "picking") return
    // The last shot out of the corner first, so as not to be in this one.
    if (shot) {
      shot = null
      clearing.restart()
    } else {
      freeze()
    }
  }

  Timer {
    id: clearing
    interval: 60
    onTriggered: capture.freeze()
  }

  function freeze() {
    if (phase !== "") return
    windows = []
    known = false
    clicked = false
    highlight = null
    selection = null
    from = null
    pointer = null
    carrying = false
    phase = "picking"
    windowSearch.running = true
    toolSearch.running = true
  }

  function end() {
    phase = ""
    settling.stop()
    holding.stop()
  }

  Process {
    id: windowSearch
    command: ["sh", "-c", "hyprctl monitors -j; printf '\\036'; hyprctl clients -j"]
    stdout: StdioCollector {
      onStreamFinished: capture.found(...text.split("\x1e"))
    }
  }

  function found(monitors, clients) {
    windows = Pick.windows(monitors, clients)
    known = true
    if (clicked) take(Pick.under(pointer.x, pointer.y, windows.concat(screens)))
    else if (pointer && !from) highlight = Pick.under(pointer.x, pointer.y, windows.concat(screens))
  }

  Process {
    id: toolSearch
    command: ["sh", "-c", "command -v gpu-screen-recorder tesseract; nova-session-pgrep -f '^gpu-screen-recorder' >/dev/null && echo recording"]
    stdout: StdioCollector {
      onStreamFinished: capture.can = {
        record: text.includes("gpu-screen-recorder"), text: text.includes("tesseract"), recording: text.includes("recording")
      }
    }
  }

  // ---- taken ----------------------------------------------------------------

  // <r>, a region, a window or a screen. Its command runs a few frames later,
  // once the screens show the still bare.
  function take(r) {
    const picked = r && able ? Pick.target(r, screens) : null
    if (phase !== "picking" || !picked) return
    if (purpose === "record") {
      settling.command = ["nova-capture-screenrecording", "--start", picked.screen, picked.logical]
        .concat(sound ? ["--with-desktop-audio"] : [], microphone ? ["--with-microphone-audio"] : [])
    } else {
      settling.command = [purpose === "text" ? "nova-capture-text" : "nova-capture-screenshot", "--take",
        picked.screen, picked.screen ? picked.pixels : picked.logical]
    }
    phase = "taken"
    settling.restart()
    holding.restart()
  }

  Timer {
    id: settling
    property var command: []
    interval: 80
    onTriggered: {
      // What is recorded is the screen as it goes on.
      const holds = capture.purpose !== "record"
      if (!holds) capture.end()
      jobs.createObject(capture, { command: command, holds: holds }).running = true
    }
  }

  Component {
    id: jobs

    Process {
      id: job
      // Whether the still waits for it. It goes on after, to save, while
      // another pick may have begun.
      property bool holds: false

      function letGo() {
        if (holds) capture.end()
        holds = false
      }

      stdout: SplitParser {
        onRead: line => { if (line === "taken") job.letGo() }
      }
      onRunningChanged: {
        if (running) return
        letGo()
        job.destroy()
      }
    }
  }

  // A command that hangs does not keep the screens still.
  Timer {
    id: holding
    interval: 10000
    onTriggered: capture.end()
  }

  // ---- the corner -----------------------------------------------------------

  function show(still, file) {
    last = { still: still, file: file }
    shot = last
  }

  function markup() {
    if (!last || !/\.png$/.test(last.file)) return
    const cut = last.file.lastIndexOf("/")
    Quickshell.execDetached(["nova-image-edit", last.still, "", last.file.slice(0, cut), last.file.slice(cut + 1)])
    shot = null
  }

  readonly property alias corner: cornerLoader.item

  LazyLoader {
    id: cornerLoader
    active: !!capture.shot

    Corner {
      screen: Array.prototype.find.call(Quickshell.screens, s => s.name === capture.focusedName) || null
      shot: capture.shot
      onMarkup: capture.markup()
      onGone: capture.shot = null
    }
  }

  // ---- the pointer and the keys ----------------------------------------------

  function hover(x, y) {
    pointer = { x: x, y: y }
    if (phase === "picking" && known) highlight = Pick.under(x, y, windows.concat(screens))
  }

  function press(x, y) {
    pointer = Pick.reach(x, y, screenAt(x, y))
    from = pointer
  }

  function drag(x, y) {
    if (!from) return
    const to = Pick.reach(x, y, screenAt(x, y))
    if (carrying) from = { x: from.x + to.x - pointer.x, y: from.y + to.y - pointer.y }
    pointer = to
    if (!selection && Pick.isClick(from, to)) return
    // A recording is of one screen, the one it began on.
    selection = Pick.clip(Pick.drawn(from, to), purpose === "record" ? screenAt(from.x, from.y) : Pick.around(screens))
  }

  function release() {
    if (!from) return
    const drew = selection
    from = null
    selection = null
    if (drew) take(drew)
    else if (known) take(Pick.under(pointer.x, pointer.y, windows.concat(screens)))
    else clicked = true
  }

  function screenAt(x, y) {
    return Pick.under(x, y, screens) || focused
  }

  readonly property var ways: ({
    [Qt.Key_Tab]: "next", [Qt.Key_Backtab]: "prev",
    [Qt.Key_Left]: "left", [Qt.Key_Right]: "right", [Qt.Key_Up]: "up", [Qt.Key_Down]: "down"
  })

  function key(event) {
    event.accepted = true
    if (phase !== "picking") return
    if (event.key === Qt.Key_Escape) end()
    else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
      take((event.modifiers & Qt.ControlModifier ? null : highlight) || focused)
    else if (event.key === Qt.Key_Space) carrying = !!from
    else if (event.key === Qt.Key_S) purpose = "screenshot"
    else if (event.key === Qt.Key_R) purpose = "record"
    else if (event.key === Qt.Key_T) purpose = "text"
    else if (event.key === Qt.Key_D) sound = !sound
    else if (event.key === Qt.Key_M) microphone = !microphone
    else if (ways[event.key])
      highlight = Pick.step(windows, highlight, pointer || { x: focused.x + focused.w / 2, y: focused.y + focused.h / 2 }, ways[event.key]) || highlight
  }

  // ---- every screen ----------------------------------------------------------

  Variants {
    model: Quickshell.screens

    PanelWindow {
      id: frame

      required property var modelData
      readonly property var area: capture.screens.find(s => s.name === modelData.name) || { x: 0, y: 0, w: 1, h: 1, ratio: 1 }
      readonly property bool inFocus: capture.focusedName === modelData.name

      screen: modelData
      visible: capture.opened
      color: "transparent"
      anchors {
        top: true
        bottom: true
        left: true
        right: true
      }
      exclusionMode: ExclusionMode.Ignore
      WlrLayershell.layer: WlrLayer.Overlay
      WlrLayershell.namespace: "nova-capture"
      WlrLayershell.keyboardFocus: capture.phase === "picking" && inFocus ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

      Item {
        id: face
        anchors.fill: parent
        focus: true
        Keys.onPressed: event => capture.key(event)
        Keys.onReleased: event => { if (event.key === Qt.Key_Space && !event.isAutoRepeat) capture.carrying = false }

        // Taken anew at every pick. Until it comes nothing is drawn: the
        // screen as it is shows through, and no dimming is caught in it.
        Loader {
          id: still
          anchors.fill: parent
          active: capture.opened
          sourceComponent: ScreencopyView {
            captureSource: frame.modelData
            live: false
            onSourceSizeChanged: {
              const ratio = Math.max(sourceSize.width, sourceSize.height) / Math.max(frame.modelData.width, frame.modelData.height)
              if (ratio > 0) capture.ratios = Object.assign({}, capture.ratios, { [frame.modelData.name]: ratio })
            }
          }
        }

        readonly property bool shown: !!still.item && still.item.hasContent && capture.phase === "picking"
        onShownChanged: if (shown && frame.inFocus) forceActiveFocus()

        // What is not dimmed here, on the edges of the screen's own pixels:
        // what is drawn, else what is highlighted.
        readonly property var hole: {
          const p = Pick.pixels(capture.selection || (capture.from ? null : capture.highlight), frame.area)
          const r = frame.area.ratio
          return p ? { x: p.x / r, y: p.y / r, w: p.w / r, h: p.h / r } : null
        }

        Item {
          anchors.fill: parent
          visible: face.shown
          opacity: visible ? 1 : 0
          clip: true

          Behavior on opacity {
            enabled: face.shown
            NumberAnimation { duration: Style.motion.quick }
          }

          Rectangle {
            visible: !face.hole
            anchors.fill: parent
            color: shade.border.color
          }

          // The dimming, one border round the hole, wide enough for any screen.
          Rectangle {
            id: shade
            readonly property int reach: 20000
            visible: !!face.hole
            x: (face.hole?.x ?? 0) - reach
            y: (face.hole?.y ?? 0) - reach
            width: (face.hole?.w ?? 0) + 2 * reach
            height: (face.hole?.h ?? 0) + 2 * reach
            color: "transparent"
            border.width: reach
            border.color: Qt.rgba(0, 0, 0, 0.4)
            antialiasing: false
          }

          // Round the hole, not over it, but at the screen's edges.
          Rectangle {
            readonly property var line: {
              if (!face.hole) return null
              const thick = Math.max(1, Math.round(Style.space(2) * frame.area.ratio)) / frame.area.ratio
              const h = face.hole
              return Object.assign({ thick: thick }, Pick.clip({ x: h.x - thick, y: h.y - thick, w: h.w + 2 * thick, h: h.h + 2 * thick },
                { x: 0, y: 0, w: face.width, h: face.height }))
            }
            visible: !!line
            x: line?.x ?? 0
            y: line?.y ?? 0
            width: line?.w ?? 0
            height: line?.h ?? 0
            color: "transparent"
            border.color: Commons.Color.accent
            border.width: line?.thick ?? 0
            border.pixelAligned: false
            antialiasing: false
          }

          // How large it is, by the pointer, on the screen that has it.
          ToolTipFace {
            readonly property var at: capture.selection && Pick.contains(frame.area, capture.pointer.x, capture.pointer.y) ? capture.pointer : null
            readonly property var size: at ? Pick.target(capture.selection, capture.screens) : null
            visible: !!size
            text: size ? size.w + " × " + size.h : ""
            x: at ? Math.min(face.width - width, at.x - frame.area.x + Style.space(12)) : 0
            y: at ? Math.min(face.height - height, at.y - frame.area.y + Style.space(12)) : 0
          }
        }

        MouseArea {
          anchors.fill: parent
          hoverEnabled: true
          acceptedButtons: Qt.LeftButton | Qt.RightButton
          // Nor is the pointer in the picture where Hyprland draws it itself.
          cursorShape: capture.phase === "taken" ? Qt.BlankCursor : capture.carrying ? Qt.ClosedHandCursor : Qt.CrossCursor
          onContainsMouseChanged: if (containsMouse) capture.hover(frame.area.x + mouseX, frame.area.y + mouseY)
          onPositionChanged: mouse => {
            if (capture.from) capture.drag(frame.area.x + mouse.x, frame.area.y + mouse.y)
            else capture.hover(frame.area.x + mouse.x, frame.area.y + mouse.y)
          }
          onPressed: mouse => {
            if (mouse.button === Qt.RightButton) capture.end()
            else capture.press(frame.area.x + mouse.x, frame.area.y + mouse.y)
          }
          onReleased: mouse => { if (mouse.button === Qt.LeftButton) capture.release() }
        }

        Tools {
          id: tools
          picker: capture
          room: face.width - 2 * Style.space(24)
          visible: face.shown && frame.inFocus
          opacity: capture.from ? 0 : 1
          x: Math.round((face.width - width) / 2)
          y: Math.round(face.height - height - Style.space(48))

          Behavior on opacity {
            NumberAnimation { duration: Style.motion.quick }
          }
        }
      }
    }
  }
}
