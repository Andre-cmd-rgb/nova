pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// The moments the wall clock moves in a way a timer cannot see: a sleep, a clock
// set, a new time zone. nova-sessiond writes $XDG_RUNTIME_DIR/nova/clock at each
// ("woke", "set" or "zone", the seconds and a count), and this says woke() for
// the whole shell, the JavaScript engine told of the zone first. What waits for
// a time of day aims its Timer again then.
QtObject {
  id: wake

  signal woke()

  readonly property string folder: Quickshell.env("XDG_RUNTIME_DIR") + "/nova"
  // The line read last; what the file held before the shell started is not
  // news.
  property string last: ""
  property bool read: false

  // A read that failed, or found the file gone, keeps the last line: the
  // same stamp read again after it is not news.
  function take(text) {
    const line = String(text || "").trim()
    const news = read && line !== "" && line !== last
    read = true
    if (line !== "") last = line
    if (!news) return
    Date.timeZoneUpdated()
    woke()
  }

  // Quickshell sees a file appear in a folder that is there, not in one made
  // after it started looking: the folder first, once.
  property bool watching: false

  property Process maker: Process {
    running: true
    command: ["mkdir", "-p", wake.folder]
    onExited: wake.watching = true
  }

  property WatchedFile stamp: WatchedFile {
    path: wake.watching ? wake.folder + "/clock" : ""
    onLoaded: wake.take(text())
    onLoadFailed: wake.take("")
  }
}
