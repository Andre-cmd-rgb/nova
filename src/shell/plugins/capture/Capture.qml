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
// screen stands still as PRINT goes down, the rest dimmed, and a window, a
// screen or a region drawn on it is taken. Tools.qml, at the bottom of the
// screen in focus, chooses what for; the command that does it is run with what
// was picked. Corner.qml then shows it in the corner.
//
// The stills are pictures grim makes, in a folder of each pick's own, and what
// is saved is cut out of them: what was seen, pixel for pixel, at any scale.
//
//   nova-shell nova.capture pick "<purpose> [sound] [microphone]"
//   nova-shell nova.capture show <still> <file>   what was saved, and a copy
//                                                 of it only Nova can write
//   nova-shell nova.capture markup                the last one, to mark up
Item {
  id: capture

  property var shell: null
  property var manifest: null

  // Whether the stills are being made, and whether they are on screen.
  readonly property bool freezing: grim.running
  property bool opened: false
  // The pick's folder, and the screens as they were, by name.
  property string folder: ""
  property var order: []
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

  // The shot in the corner, and the last screenshot, for its key.
  property var shot: null
  property var last: null

  // A screen's own pixels to one of Hyprland's, by its name, as its still says.
  property var ratios: ({})
  readonly property var screens: Array.prototype.map.call(Quickshell.screens, s => ({
    name: s.name, x: s.x, y: s.y, w: s.width, h: s.height, ratio: ratios[s.name] || 1, still: order.indexOf(s.name)
  }))
  property string focusedName: Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : screens.length ? screens[0].name : ""
  readonly property var focused: screens.find(s => s.name === focusedName) || screens[0]

  // Where each screen is, and where it was as the stills were made: they are
  // of no use once one comes, goes or moves.
  readonly property string layout: JSON.stringify(Array.prototype.map.call(Quickshell.screens, s => [s.name, s.x, s.y, s.width, s.height]))
  property string frozen: ""
  onLayoutChanged: if (opened) cancel()

  property var lock: shell ? shell.serviceFor("nova.lock") : null
  readonly property bool locked: !!lock && lock.locked === true
  // The stills would be there again, with the keys, once it is unlocked.
  onLockedChanged: if (locked && opened) cancel()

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
    onPressed: capture.opened ? capture.cancel() : capture.ask("screenshot")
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
    if (opened || freezing || locked) return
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
    if (opened || freezing) return
    windows = []
    known = false
    clicked = false
    highlight = null
    selection = null
    from = null
    pointer = null
    carrying = false
    order = screens.map(s => s.name)
    frozen = layout
    folder = Quickshell.env("XDG_RUNTIME_DIR") + "/nova/still-" + Date.now()
    // A screen that is off may never give its picture; and a shell that died
    // left its stills, megabytes of memory each.
    grim.command = ["sh", "-c", `mkdir -p "$1" && cd "$1" || exit
      find .. -maxdepth 1 -name 'still-*' -mmin +2 -exec rm -rf -- {} + &
      shift; i=0
      for screen; do timeout 5 grim -t ppm -o "$screen" $i.ppm & i=$((i + 1)); done
      wait`, "sh", folder].concat(order)
    grim.running = true
    windowSearch.running = true
    toolSearch.running = true
  }

  Process {
    id: grim
    onExited: {
      if (!capture.locked && capture.frozen === capture.layout) {
        capture.opened = true
        return
      }
      capture.cancel()
      if (!capture.locked) clearing.restart()
    }
  }

  function cancel() {
    opened = false
    Quickshell.execDetached(["rm", "-rf", "--", folder])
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
    command: ["sh", "-c", "command -v gpu-screen-recorder tesseract; nova-session-pgrep -f '^gpu-screen-recorder .*/nova/recordings/' >/dev/null && echo recording"]
    stdout: StdioCollector {
      onStreamFinished: capture.can = {
        record: text.includes("gpu-screen-recorder"), text: text.includes("tesseract"), recording: text.includes("recording")
      }
    }
  }

  // ---- taken ----------------------------------------------------------------

  // <r>, a region, a window or a screen, handed to its command, which takes
  // the stills away once it is done with them.
  function take(r) {
    const picked = r && able ? Pick.target(r, screens) : null
    if (!opened || !picked) return
    if (purpose === "record") {
      cancel()
      Quickshell.execDetached(["nova-capture-screenrecording", "--start", picked.screen, picked.logical]
        .concat(sound ? ["--with-desktop-audio"] : [], microphone ? ["--with-microphone-audio"] : []))
    } else {
      opened = false
      Quickshell.execDetached([purpose === "text" ? "nova-capture-text" : "nova-capture-screenshot", "--take",
        folder, picked.w + "x" + picked.h].concat(...picked.parts))
    }
  }

  function unreadable() {
    if (!opened) return
    cancel()
    Quickshell.execDetached(["nova-notification-send", "-u", "critical", "--", "The screen could not be read",
      "Try again; if it goes on, log out and in."])
  }

  // ---- the corner -----------------------------------------------------------

  function show(still, file) {
    shot = { still: still, file: file, screen: focusedName }
    if (/\.png$/.test(file)) last = shot
  }

  function markup() {
    if (!last) return
    const cut = last.file.lastIndexOf("/")
    Quickshell.execDetached(["nova-image-edit", last.still, "", last.file.slice(0, cut), last.file.slice(cut + 1)])
    shot = null
  }

  readonly property alias corner: cornerLoader.item

  LazyLoader {
    id: cornerLoader
    active: !!capture.shot

    Corner {
      // The one in focus as it came: another may be while it is dragged there.
      screen: Array.prototype.find.call(Quickshell.screens, s => s.name === capture.shot?.screen) || null
      shot: capture.shot
      onMarkup: capture.markup()
      onGone: capture.shot = null
    }
  }

  // ---- the pointer and the keys ----------------------------------------------

  function hover(x, y) {
    pointer = { x: x, y: y }
    if (known) highlight = Pick.under(x, y, windows.concat(screens))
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
    if (event.key === Qt.Key_Escape) cancel()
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
      readonly property var area: capture.screens.find(s => s.name === modelData.name) || { x: 0, y: 0, w: 1, h: 1, ratio: 1, still: -1 }
      readonly property bool inFocus: capture.focusedName === modelData.name

      screen: modelData
      // Once its still is there; the still is read again at the screen's scale
      // as the window comes, which is no reason to go.
      property bool ready: false
      visible: capture.opened && ready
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
      WlrLayershell.keyboardFocus: inFocus ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
      onVisibleChanged: if (visible && inFocus) face.forceActiveFocus()

      Item {
        id: face
        anchors.fill: parent
        focus: true
        Keys.onPressed: event => capture.key(event)
        Keys.onReleased: event => { if (event.key === Qt.Key_Space && !event.isAutoRepeat) capture.carrying = false }

        Image {
          id: still
          anchors.fill: parent
          // picture-paths: grim's, in a folder of the shell's own
          source: capture.opened && frame.area.still >= 0 ? Util.fileUrl(capture.folder + "/" + frame.area.still + ".ppm") : ""
          asynchronous: Util.loadsAsync(source)
          cache: false
          retainWhileLoading: true
          // One of its pixels is one of the screen's.
          smooth: false
          onStatusChanged: {
            if (status === Image.Error) capture.unreadable()
            else if (status === Image.Null) frame.ready = false
            else if (status === Image.Ready) {
              capture.ratios = Object.assign({}, capture.ratios, { [frame.modelData.name]: implicitWidth / frame.modelData.width })
              frame.ready = true
            }
          }
        }

        // What is not dimmed here, on the edges of the screen's own pixels:
        // what is drawn, else what is highlighted.
        readonly property var hole: {
          const p = Pick.pixels(capture.selection || (capture.from ? null : capture.highlight), frame.area)
          const r = frame.area.ratio
          return p ? { x: p.x / r, y: p.y / r, w: p.w / r, h: p.h / r } : null
        }

        Item {
          anchors.fill: parent
          opacity: frame.visible ? 1 : 0
          clip: true

          Behavior on opacity {
            enabled: frame.visible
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
          cursorShape: capture.carrying ? Qt.ClosedHandCursor : Qt.CrossCursor
          onContainsMouseChanged: if (containsMouse) capture.hover(frame.area.x + mouseX, frame.area.y + mouseY)
          onPositionChanged: mouse => {
            if (capture.from) capture.drag(frame.area.x + mouse.x, frame.area.y + mouse.y)
            else capture.hover(frame.area.x + mouse.x, frame.area.y + mouse.y)
          }
          onPressed: mouse => {
            if (mouse.button === Qt.RightButton) capture.cancel()
            else capture.press(frame.area.x + mouse.x, frame.area.y + mouse.y)
          }
          onReleased: mouse => { if (mouse.button === Qt.LeftButton) capture.release() }
        }

        Tools {
          id: tools
          picker: capture
          room: face.width - 2 * Style.space(24)
          visible: frame.inFocus
          opacity: capture.from ? 0 : 1
          x: sharp((face.width - width) / 2) + Style.nudge
          y: sharp(face.height - height - Style.space(48)) + Style.nudge

          Behavior on opacity {
            NumberAnimation { duration: Style.motion.quick }
          }
        }
      }
    }
  }
}
