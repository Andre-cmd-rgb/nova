import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import "ClipboardHistory.js" as ClipboardHistory

// What was copied, newest first, kept in clipboard-history.json: 300 entries
// at most, fewer of big ones (ClipboardHistory.added). Two wl-paste watchers
// hand each copy to nova-clipboard-capture, which prints it as an entry. What
// an entry left behind, its picture or the file its text was edited in, goes
// with it.
Item {
  id: history

  readonly property int limit: 300
  property var entries: []

  readonly property string folder: Commons.Color.stateHome + "/nova/"
  readonly property string pictures: folder + "clipboard-images/"
  // The texts opened in the editor; gone with the login, too.
  readonly property string texts: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/clipboard/"

  function textFile(entry) {
    return texts + Qt.md5(entry.text) + ".txt"
  }

  // <line> is an entry as nova-clipboard-capture prints it.
  function add(line) {
    const copied = ClipboardHistory.entry(ClipboardHistory.json(line))
    if (!copied) return
    copied.at = Math.floor(Date.now() / 1000)
    const before = entries
    entries = ClipboardHistory.added(before, copied, limit)
    save()
    forget(before.filter(entry => !entries.includes(entry) && !ClipboardHistory.same(entry, copied)))
  }

  // The newest entry is what would be pasted now: the clipboard goes with it.
  function drop(place) {
    const gone = entries[place]
    if (!gone) return
    entries = entries.filter(entry => entry !== gone)
    save()
    forget([gone])
    if (place === 0) Quickshell.execDetached(["wl-copy", "--clear"])
  }

  function clear() {
    entries = []
    save()
    Quickshell.execDetached(["rm", "-rf", "--", pictures, texts])
    Quickshell.execDetached(["wl-copy", "--clear"])
  }

  function forget(gone) {
    const files = gone.map(entry => entry.type === "text" ? textFile(entry) : entry.path).filter(path => path.startsWith(pictures) || path.startsWith(texts))
    if (files.length > 0) Quickshell.execDetached(["rm", "-f", "--"].concat(files))
  }

  function save() {
    file.setText(JSON.stringify(entries) + "\n")
  }

  // Read once, as the shell starts: from then on the file is this history's,
  // and the copies go on top of it.
  property bool begun: false
  function begin(text) {
    if (begun) return
    begun = true
    entries = ClipboardHistory.parse(text)
    tidy.running = true
  }

  FileView {
    id: file
    path: history.folder + "clipboard-history.json"
    printErrors: false
    onLoaded: history.begin(text())
    onLoadFailed: history.begin("[]")
  }

  // The pictures no entry names go, before a copy can add one.
  Process {
    id: tidy
    command: ["nova-clipboard-capture", "tidy"]
    onExited: textWatch.running = imageWatch.running = true
  }

  Watch {
    id: textWatch
    kind: "text"
    job: "text"
  }

  Watch {
    id: imageWatch
    kind: "image/png"
    job: "image"
  }

  // wl-paste runs the capture for what is on the clipboard already and at
  // every copy of <kind>, and ends with the shell however that ends. One that
  // dies is started again: copying would go on, and the history miss it all.
  component Watch: Process {
    id: watch
    required property string kind
    required property string job
    command: ["setpriv", "--pdeathsig", "TERM", "wl-paste", "--type", kind, "--watch", "nova-clipboard-capture", job]
    stdout: SplitParser {
      onRead: line => history.add(line)
    }
    onExited: again.restart()
    property Timer again: Timer {
      interval: 5000
      onTriggered: watch.running = true
    }
  }
}
