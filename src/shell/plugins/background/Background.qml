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
  // its own file went with its theme, and whether the change is not to be
  // seen (the same picture, drawn sharper).
  property url last: ""
  property bool quiet: false

  // Each screen's own picture, by the screen's key; kept in `kept`.
  property var own: ({})

  // A theme's colours and shell settings, held until its picture comes in.
  property var theme: null

  readonly property alias desktops: screens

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
    last = options.from ? Util.fileUrl(options.from) : ""
    serial++
    path = named
    file = options.file || named
    picture = Util.fileUrl(named) + "?v=" + serial
    known = true
    last = ""
    quiet = false
  }

  function readLink() {
    linkReader.running = true
  }

  // A picture that cannot be read, on <desktop>: a screen's own gives way to
  // the others'; the others' to what the link names, or the first that
  // nova-theme offers, looked for once.
  property string lostFor: ""
  function lost(desktop) {
    if (own[keyOf(desktop.modelData)]) return setOwn(desktop.modelData, "")
    if (finder.running || lostFor === path) return
    lostFor = path
    finder.running = true
  }

  // One just chosen that is no picture: what is shown stays, and choosing it
  // again tries again.
  function refused() {
    file = ""
  }

  // As the picture starts to come in, or when none does in time.
  function takeTheme() {
    if (!theme) return
    const { colors, shell } = theme
    theme = null
    themeLate.stop()
    Commons.Color.loadColors(colors)
    Commons.Color.loadShell(shell)
    Style.scheduleRefresh()
  }

  // A double-click on the desktop.
  function pick(theme) {
    Quickshell.execDetached(theme ? ["nova-theme", "pick"] : ["nova-theme", "bg", "pick"])
  }

  Process {
    id: linkReader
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
    command: ["sh", "-c", "readlink -e -- \"$1\" || nova-theme bg list | head -n 1", "sh", background.link]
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

    function refresh(): void {
      background.readLink()
    }

    // Chosen for every screen.
    function set(path: string): void {
      if (Object.keys(background.own).length > 0) background.keep({})
      if (path !== background.file) background.bring(path, {})
    }

    function swap(path: string): void {
      background.bring(path, { quiet: true })
    }

    // <finalPath> names <path> by way of the theme in use, and stays when
    // the theme is made again.
    function themeTransition(fromPath: string, path: string, finalPath: string, colorsB64: string, shellB64: string): void {
      background.theme = { colors: Util.decodeBase64(colorsB64), shell: Util.decodeBase64(shellB64) }
      if (path === background.file) return background.takeTheme()
      themeLate.restart()
      background.bring(finalPath || path, { file: path, from: fromPath })
    }
  }

  Timer {
    id: themeLate
    interval: 200
    onTriggered: background.takeTheme()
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
    readLink()
  }

  Variants {
    id: screens
    model: Quickshell.screens

    Desktop {
      plugin: background
    }
  }
}
