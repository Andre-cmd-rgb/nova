// platform: wayland
import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Ui

// Ui/DrawOnChange on the shell's only window, still, as the desktop is when
// the bar is hidden under a fullscreen window and the compositor sends it no
// frames: with one window shown, Qt's threaded render loop advances the
// shell's animations in that window's frames alone (QSGThreadedRenderLoop::
// startOrStopAnimationTimer), and a window with its updates off draws none.
// Ui/AnimationClock's windows, shown and never drawn, keep Qt on a clock of
// its own. Checked:
//
//   - an animation of a property of no window, started while the window is
//     still, runs to its end on time (without the clock's windows it never
//     ended, nor did any timer);
//   - the window is still again after it;
//   - with the window hidden too, the clock's windows the only ones shown,
//     an animation still ends on time.
ShellRoot {
  id: test

  property real value: 0
  property bool shown: true

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  PanelWindow {
    id: still

    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    visible: drawing.mapped && test.shown
    WlrLayershell.layer: WlrLayer.Background
    WlrLayershell.namespace: "test-alone"

    DrawOnChange {
      id: drawing
      window: still
      content: ["red"]
    }

    Rectangle {
      anchors.fill: parent
      color: "red"
    }
  }

  AnimationClock { }

  NumberAnimation {
    id: slide
    target: test
    property: "value"
    from: 0
    to: 1
    duration: 300
  }

  // Runs <then> once <ready> holds, or fails <what> after <ms>.
  property var waiting: null
  function waitFor(ready, ms, what, then) {
    waiting = { ready: ready, until: Date.now() + ms, what: what, then: then }
    poll.start()
  }
  Timer {
    id: poll
    interval: 20
    repeat: true
    onTriggered: {
      const w = test.waiting
      if (w.ready()) {
        stop()
        w.then()
      } else if (Date.now() > w.until) {
        stop()
        test.check(false, w.what)
        test.finish()
      }
    }
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  Component.onCompleted: Qt.callLater(function () {
    waitFor(() => !still.updatesEnabled, 3000, "the window goes still", function () {
      test.check(true, "the window goes still")
      animate()
    })
  })

  // Runs <slide> and checks that it ends on time, <what> said of it.
  function timed(what, then) {
    const started = Date.now()
    test.value = 0
    slide.start()
    waitFor(() => !slide.running, 4000, what, function () {
      const took = Date.now() - started
      test.check(test.value === 1 && took < 1000, what + ", within a second (" + took + " ms for 300)")
      then()
    })
  }

  function animate() {
    timed("an animation of no window's property ends while the window is the only other one", function () {
      waitFor(() => !still.updatesEnabled, 3000, "the window goes still again after", function () {
        test.check(true, "the window goes still again after")
        test.shown = false
        timed("an animation ends with the clock's windows the only ones shown", test.finish)
      })
    })
  }
}
