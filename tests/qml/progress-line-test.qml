import QtQuick
import Quickshell
import qs.Commons as Commons
import qs.Ui

// The shell's one progress line (Ui/ProgressLine.qml). A new share slides
// in; the line itself resized (Settings' window widened) takes its fill with
// it at once, not sliding after it; a line out of sight takes a new share at
// once; and a share not known (-1) leaves the track still and empty, nothing
// moving on it while it waits.
ShellRoot {
  id: test

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function fill(line) { return line.children[1] }
  function moving(line) { return line.children.filter(c => c.visible).length }

  Item {
    ProgressLine { id: line; width: 200; fraction: 0.5; slides: false }
    ProgressLine { id: still; width: 200; fraction: -1 }
  }

  property int step: 0

  Timer {
    interval: 400
    repeat: true
    running: true
    onTriggered: test.next()
  }

  function next() {
    switch (step++) {
    case 0:
      check(fill(line).visible && fill(line).width === 100, "half a line is half filled")
      check(Qt.colorEqual(fill(line).color, Commons.Color.accent), "in the accent, as work under way is")
      line.slides = true
      line.width = 400
      check(fill(line).width === 200, "a line made wider takes its fill with it at once")
      line.fraction = 1
      check(fill(line).width < 400, "a new share slides in")
      break
    case 1:
      check(fill(line).width === 400, "and is there a moment later")
      line.slides = false
      line.fraction = 0.25
      check(fill(line).width === 100, "a line out of sight takes a new share at once")
      break
    case 2:
      check(still.height > 0 && !fill(still).visible && moving(still) === 1,
        "a share not known is the track alone, still")
      line.fraction = -1
      check(!fill(line).visible && moving(line) === 1, "and so is one that stops knowing")
      console.log("DONE")
      Qt.quit()
      break
    }
  }
}
