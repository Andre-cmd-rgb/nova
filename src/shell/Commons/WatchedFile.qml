import QtQuick
import Quickshell.Io

// A file followed as it changes: loaded() or loadFailed() at each change. A
// FileView's reload() does nothing while a read of the file is under way, so a
// load that followed a change is followed by one more, a moment later, which
// finds the file as the last change left it.
FileView {
  id: file

  watchChanges: true
  printErrors: false

  // The changes heard, and how many of them a load since has answered.
  property int heard: 0
  property int answered: 0

  onFileChanged: {
    heard++
    reload()
  }
  onLoaded: settle()
  onLoadFailed: settle()

  function settle() {
    if (answered === heard) return
    answered = heard
    again.restart()
  }

  property Timer again: Timer {
    interval: 200
    onTriggered: file.reload()
  }
}
