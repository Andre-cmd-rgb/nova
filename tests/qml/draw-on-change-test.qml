// platform: wayland
import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Ui

// Ui/DrawOnChange on a background layer, as the desktop has it, beside a
// window with an animation in it: Qt asks every window of the shell for a
// frame when an animation starts in any of them, and each frame of a layer
// under the windows has the compositor blur the screen again. Checked:
//
//   - once its picture is on screen, the window's updates go off;
//   - an animation starting in the other window draws no frame of it;
//   - a change turns them on, and they go off again only once it is drawn;
//   - while busy, they stay on;
//   - hidden, it is hidden with its updates on, and shown again it draws its
//     picture before they go off: a window hidden with its updates off kept
//     its render thread's swapchain for the surface hiding destroys, and
//     shown again drew into nothing (a black desktop until the shell
//     restarted);
//   - after frames Qt synced and gave up before swapping (a lost device, a
//     swapchain out of date), it is drawn again, the change in a new frame,
//     as one given up before its sync never had it, and a change still lets
//     it go still once drawn: the count of those frames no longer holds it
//     open until as many more come.
ShellRoot {
  id: test

  property color paint: "red"
  property bool show: true
  property bool hold: false
  // The still window's updatesEnabled each time it was hidden or shown.
  property var atVisible: []

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  PanelWindow {
    id: still

    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    visible: drawing.mapped
    WlrLayershell.layer: WlrLayer.Background
    WlrLayershell.namespace: "test-still"
    onVisibleChanged: test.atVisible = test.atVisible.concat([visible + ":" + updatesEnabled])

    DrawOnChange {
      id: drawing
      window: still
      shown: test.show
      content: [test.paint]
      busy: test.hold
    }

    Rectangle {
      anchors.fill: parent
      color: test.paint
    }

    // The frames the still window has shown.
    Item {
      id: probe
      property int frames: 0
      Connections {
        target: probe.Window.window
        function onFrameSwapped() { probe.frames++ }
      }
    }
  }

  PanelWindow {
    id: other

    anchors { top: true; left: true }
    implicitWidth: 100
    implicitHeight: 100
    exclusionMode: ExclusionMode.Ignore
    color: "black"
    WlrLayershell.layer: WlrLayer.Top

    Rectangle {
      id: mover
      width: 10
      height: 10
      color: "white"
      NumberAnimation on x { id: move; running: false; from: 0; to: 90; duration: 200 }
    }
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
  // Runs <then> after <ms>.
  function after(ms, then) {
    const t = Qt.createQmlObject("import QtQuick; Timer {}", test)
    t.interval = ms
    t.triggered.connect(function () { t.destroy(); then() })
    t.start()
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  Component.onCompleted: Qt.callLater(stillAtFirst)

  function stillAtFirst() {
    waitFor(() => !still.updatesEnabled && probe.frames > 0, 3000, "the window's updates go off once its picture is drawn", function () {
      test.check(true, "the window's updates go off once its picture is drawn")
      after(100, animationElsewhere)
    })
  }

  function animationElsewhere() {
    const frames = probe.frames
    move.start()
    after(400, function () {
      test.check(probe.frames === frames && !still.updatesEnabled, "an animation starting in another window draws no frame of it")
      change()
    })
  }

  function change() {
    const frames = probe.frames
    test.paint = "blue"
    test.check(still.updatesEnabled, "a change turns its updates on")
    waitFor(() => !still.updatesEnabled, 3000, "and they go off again", function () {
      test.check(probe.frames > frames, "only once the change is drawn")
      busy()
    })
  }

  function busy() {
    test.hold = true
    test.check(still.updatesEnabled, "busy turns them on")
    after(400, function () {
      test.check(still.updatesEnabled, "and holds them on")
      test.hold = false
      waitFor(() => !still.updatesEnabled, 3000, "they go off again after", hide)
    })
  }

  function hide() {
    test.show = false
    waitFor(() => !still.visible, 1000, "the window is hidden", function () {
      test.check(JSON.stringify(test.atVisible.slice(-1)) === JSON.stringify(["false:true"]), "it is hidden with its updates on")
      after(200, showAgain)
    })
  }

  function showAgain() {
    const frames = probe.frames
    test.show = true
    waitFor(() => still.visible && !still.updatesEnabled, 3000, "shown again, its updates go off again", function () {
      test.check(probe.frames > frames, "shown again, it draws its picture before they go off")
      lostFrame()
    })
  }

  // Two frames synced (afterAnimating) and never swapped, as Qt gives one up
  // when it fails to begin it: set by hand, as a test cannot make Qt give a
  // frame up. A second later the change is synced into a new frame, and the
  // updates go off once that is drawn.
  function lostFrame() {
    drawing.syncs += 2
    const lost = drawing.syncs
    drawing.owed = lost
    drawing.dirty = false
    waitFor(() => drawing.owed > lost && !still.updatesEnabled, 3000, "after frames never swapped, the change is drawn in a new frame and its updates go off again", function () {
      test.check(true, "after frames never swapped, the change is drawn in a new frame and its updates go off again")
      const frames = probe.frames
      test.paint = "green"
      waitFor(() => !still.updatesEnabled, 3000, "after frames never swapped, a change lets them go off once drawn", function () {
        test.check(probe.frames > frames, "after frames never swapped, a change lets them go off once drawn")
        test.finish()
      })
    })
  }
}
