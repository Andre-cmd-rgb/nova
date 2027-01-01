import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons

// The desktop's background: one picture on every screen, or a screen's own,
// each shown by its Desktop.qml. nova-theme says what changed through the
// `background` IPC target; as the shell starts, the picture is the one
// $XDG_STATE_HOME/nova/current/background links to.
Item {
  id: background

  readonly property string link: Commons.Color.stateHome + "/nova/current/background"

  // Every screen's picture, but for one with its own: the file, as it was
  // named and with its links followed; its URL, another at each change, as a
  // theme's next picture can be a new file by the last one's path; and
  // whether it is known yet.
  property string path: ""
  property string file: ""
  property url picture: ""
  property bool known: false
  property int serial: 0

  // For the change being made: what the last picture is read from, where
  // its own file went with its theme, and whether the picture comes at once,
  // for one that could not be read.
  property url last: ""
  property bool quiet: false

  // Each screen's own picture, by the screen's key; kept in `kept`.
  property var own: ({})

  readonly property alias desktops: screens
  // Whether a screen still shows the last picture alone.
  readonly property bool reading: screens.instances.some(desktop => desktop.reading)
  // Whether every screen has its picture, or has waited a second for it.
  readonly property bool up: screens.instances.length > 0 && screens.instances.every(desktop => desktop.visible)

  // A monitor is the same one on another port.
  function keyOf(screen) {
    return screen.serialNumber ? screen.model + " " + screen.serialNumber : screen.name
  }

  function pictureOf(screen) {
    const mine = own[keyOf(screen)]
    return mine ? Util.fileUrl(mine) : picture
  }

  // <path> on <screen> alone; "" for the same as the others again.
  function setOwn(screen, path) {
    const next = Object.assign({}, own)
    if (path) next[keyOf(screen)] = path
    else delete next[keyOf(screen)]
    keep(next)
  }

  function keep(next) {
    own = next
    kept.setText(JSON.stringify(next, null, 2) + "\n")
  }

  function bring(next, options) {
    const named = String(next || "").trim()
    if (!named) return
    quiet = !!options.quiet
    if (!quiet) unread = []
    last = options.from ? Util.fileUrl(options.from) : ""
    serial++
    path = named
    file = options.file || named
    picture = Util.fileUrl(named) + "?v=" + serial
    known = true
    last = ""
    quiet = false
  }

  // A picture that cannot be read, on <desktop>: a screen's own gives way to
  // the others'; the others' to what the link names, or the first that
  // nova-theme offers, but for those found unreadable since one was chosen.
  property var unread: []
  function lost(desktop) {
    if (own[keyOf(desktop.modelData)]) return setOwn(desktop.modelData, "")
    if (finder.running || unread.includes(path) || unread.length >= 20) return
    unread = unread.concat(path, file)
    finder.running = true
  }

  // One just chosen that is no picture: what is shown stays, and choosing it
  // again tries again.
  function refused() {
    file = ""
  }

  // A double-click on the desktop.
  readonly property var picker: ["nova-theme", "bg", "pick"]
  function pick() {
    Quickshell.execDetached(picker)
  }

  // A right click, at <x>, <y> of <screen>: a menu, there only while it shows.
  property var clicked: null
  readonly property alias menu: menuLoader.item
  function openMenu(screen, x, y) {
    menuLoader.active = false
    clicked = { screen: screen, x: x, y: y }
    menuLoader.active = true
  }

  LazyLoader {
    id: menuLoader

    DesktopMenu {
      id: menu
      place: background.clicked
      entries: [
        { glyph: "\uf03e", label: "Change wallpaper…", run: background.picker },
        { glyph: "\u{F0379}", label: "Displays", run: ["nova-settings", "displays"] },
        { glyph: "\ue615", label: "Settings", run: ["nova-settings"] }
      ]
      onGone: Qt.callLater(background.menuGone, menu)
    }
  }
  function menuGone(one) {
    if (menu === one) menuLoader.active = false
  }

  Process {
    id: linkReader
    running: true
    command: ["readlink", "-f", background.link]
    stdout: StdioCollector {
      onStreamFinished: {
        const file = text.trim()
        if (file !== background.file) background.bring(file, {})
        background.known = true
      }
    }
  }

  Process {
    id: finder
    command: ["sh", "-c", "{ readlink -e -- \"$1\"; nova-theme bg list; } | grep -vxFe \"$2\" | head -n 1", "sh", background.link,
      background.unread.join("\n")]
    stdout: StdioCollector {
      onStreamFinished: background.bring(text, { quiet: true })
    }
  }

  FileView {
    id: kept
    path: Commons.Color.stateHome + "/nova/screen-backgrounds.json"
    atomicWrites: true
    blockLoading: true
    printErrors: false
  }

  IpcHandler {
    target: "background"

    // Chosen for every screen.
    function set(path: string): void {
      if (Object.keys(background.own).length > 0) background.keep({})
      // The same one too: the file may hold another picture by now.
      background.bring(path, {})
    }

    // A theme's colours at once, as the windows take them, and its picture.
    // <finalPath> names <path> by way of the theme in use, and stays when
    // the theme is made again.
    function themeTransition(fromPath: string, path: string, finalPath: string, colorsB64: string, shellB64: string): void {
      Commons.Color.loadColors(Util.decodeBase64(colorsB64))
      Commons.Color.loadShell(Util.decodeBase64(shellB64))
      Style.scheduleRefresh()
      if (path !== background.file) background.bring(finalPath || path, { file: path, from: fromPath })
    }
  }

  // What Settings and the picker would wait for as they open (a new
  // picture's thumbnail, Nova's after an update) is made a while after.
  onPathChanged: aheadOfPickers.restart()
  Timer {
    id: aheadOfPickers
    interval: 10000
    onTriggered: Commons.Backgrounds.read()
  }

  Component.onCompleted: {
    try {
      own = JSON.parse(kept.text() || "{}") || {}
    } catch (e) {
      own = {}
    }
  }

  Variants {
    id: screens
    model: Quickshell.screens

    Desktop {
      plugin: background
    }
  }
}
