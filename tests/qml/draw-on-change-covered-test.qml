// platform: wayland
// quickshell: updates-on-stale-request.patch
import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Ui

// Ui/DrawOnChange on a window the compositor hid for a while and sent no
// frame callback, as Hyprland does the desktop under a fullscreen window: a
// frame it drew hidden waits for a callback, an animation started meanwhile
// asks every window for a frame, and Qt, waiting, keeps that request pending
// (QWaylandWindow::requestUpdate). The callback comes once the window shows
// again, after Qt has counted it hidden, and then delivers nothing
// (doHandleFrameCallback), and while a request is pending Qt drops every
// later one (QWindow::requestUpdate): the change the gate asks to draw next
// was never drawn. Nova's Quickshell drops the stale request as a window's
// updates go back on (packaging/quickshell/updates-on-stale-request.patch).
// Checked:
//
//   - the window, covered by an opaque one, draws a change;
//   - a change after the cover is gone is drawn too.
//
// The compositor's frames are counted on a small window over the cover that
// draws itself again at each one while <pacing>, so that each step waits for
// the compositor to have shown what the last one changed.
ShellRoot {
  id: test

  property bool red: false
  property int frames: 0
  property int coverFrames: 0
  property int paced: 0
  property bool pacing: false
  property real value: 0

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  PanelWindow {
    id: still

    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Ignore
    color: test.red ? "red" : "blue"
    visible: drawing.mapped
    WlrLayershell.layer: WlrLayer.Background
    WlrLayershell.namespace: "test-covered"

    DrawOnChange {
      id: drawing
      window: still
      content: [test.red]
    }

    Item {
      id: inside
      Connections {
        target: inside.Window.window
        function onFrameSwapped() { test.frames++ }
      }
    }
  }

  // Opaque and over all of it: the compositor sends what it hides no frame
  // callback.
  PanelWindow {
    id: cover

    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Ignore
    color: "black"
    surfaceFormat.opaque: true
    visible: false
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.namespace: "test-cover"

    Item {
      id: coverInside
      Connections {
        target: coverInside.Window.window
        function onFrameSwapped() { test.coverFrames++ }
      }
    }
  }

  // Over the cover, drawn again at each frame of the compositor's while
  // <pacing>: each frame of it is one the compositor showed.
  PanelWindow {
    id: pacer

    implicitWidth: 8
    implicitHeight: 8
    anchors { bottom: true; right: true }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "test-pacer"

    Rectangle {
      id: dot
      property bool flip: false
      anchors.fill: parent
      color: flip ? "white" : "grey"
    }

    Item {
      id: pacerInside
      Connections {
        target: pacerInside.Window.window
        function onFrameSwapped() {
          test.paced++
          if (test.pacing) dot.flip = !dot.flip
        }
      }
    }
  }

  AnimationClock { }

  NumberAnimation {
    id: slide
    target: test
    property: "value"
    from: 0
    to: 1
    // Longer than QtWayland takes to count a window hidden whose frame
    // callback does not come (100 ms, looked at every 100 ms).
    duration: 500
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

  // Runs <then> once the compositor has shown three more frames, after
  // what was changed last: one of them, at least, shows it.
  function shown(what, then) {
    const from = test.paced
    test.pacing = true
    dot.flip = !dot.flip
    waitFor(() => test.paced >= from + 3, 3000, what, function () {
      test.pacing = false
      then()
    })
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  Component.onCompleted: Qt.callLater(function () {
    waitFor(() => !still.updatesEnabled, 3000, "the window goes still", function () {
      cover.visible = true
      waitFor(() => test.coverFrames > 0, 3000, "the cover is drawn", function () {
        shown("the compositor shows the cover", covered)
      })
    })
  })

  function covered() {
    const drawn = test.frames
    test.red = true
    waitFor(() => test.frames > drawn && !still.updatesEnabled, 3000, "the window, covered, draws a change", function () {
      test.check(true, "the window, covered, draws a change")
      // Asks every window for a frame as it starts, the covered one while
      // it waits for a frame callback that does not come.
      slide.start()
      waitFor(() => !slide.running, 3000, "an animation ends while the window is covered", function () {
        cover.visible = false
        shown("the compositor shows the window again", uncovered)
      })
    })
  }

  function uncovered() {
    const drawn = test.frames
    test.red = false
    waitFor(() => test.frames > drawn, 2000, "a change after the cover is gone is drawn", function () {
      test.check(true, "a change after the cover is gone is drawn")
      test.finish()
    })
  }
}
