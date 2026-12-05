import QtQuick
import Quickshell
import qs.Ui

// Ui/Remap with a window whose screen moves, as at a dock or an undock:
// pending from the first move, so that the window can read its first frame
// meanwhile; remapped once the screen has been still a fifth of a second
// and the window is ready, not before; and after a second all the same when
// it never is.
ShellRoot {
  id: test

  property int step: 0
  property int waited: 0
  property bool ready: false
  property int remaps: 0
  property real movedAt: 0

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  QtObject {
    id: screen
    property int x: 2560
    property int y: 0
  }

  QtObject {
    id: window
    property var screen: screen
  }

  Remap {
    id: remap
    window: window
    ready: test.ready
    onRemappingChanged: if (remapping) test.remaps++
  }

  Timer {
    interval: 10
    repeat: true
    running: true
    onTriggered: {
      test.waited++
      if (test.waited > 500) {
        check(false, "step " + test.step + " done in 5 s")
        console.log("DONE")
        Qt.quit()
        return
      }
      switch (test.step) {
      case 0:
        // Undocked: the screen slides to x=0, in two moves.
        test.movedAt = Date.now()
        screen.x = 1280
        screen.x = 0
        check(remap.pending && !remap.remapping, "pending from the first move")
        test.waited = 0
        test.step = 1
        break
      case 1:
        // Still for long enough, but the picture not read yet: from the
        // moment it is due, when a remap would start.
        if (!remap.due) return
        const still = Date.now() - test.movedAt
        check(still >= 180, "due once the screen is still a fifth of a second (" + still + " ms)")
        check(remap.pending && test.remaps === 0, "not remapped before the window is ready")
        test.ready = true
        check(remap.remapping && test.remaps === 1, "remapped as soon as it is")
        test.waited = 0
        test.step = 2
        break
      case 2:
        if (remap.pending) return
        check(test.remaps === 1, "once")
        // Docked: never ready, as when the picture cannot be read.
        test.ready = false
        test.movedAt = Date.now()
        screen.x = 2560
        test.waited = 0
        test.step = 3
        break
      case 3:
        if (test.remaps < 2) return
        const after = Date.now() - test.movedAt
        check(after >= 1150, "never ready, remapped a second after it is still all the same (" + after + " ms)")
        console.log("DONE")
        Qt.quit()
        break
      }
    }
  }
}
