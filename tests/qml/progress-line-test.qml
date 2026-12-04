import QtQuick
import Quickshell
import qs.Commons as Commons
import qs.Ui
import "lib"

// The shell's one progress line (Ui/ProgressLine.qml). A new share slides
// in; the line itself resized (Settings' window widened) takes its fill with
// it at once, not sliding after it; a line out of sight takes a new share at
// once. A share not known (-1) is a short piece of the fill sweeping along
// the track, as macOS's indeterminate bar is, cut to the track at its ends;
// its one animation stops while the line is hidden, or its window is, and
// once the share is known.
ShellRoot {
  id: test

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function fill(line) { return line.children[1] }
  function piece(line) { return line.children[2] }

  Waiter { id: waiter }

  // In a window: the piece sweeps only in a window shown.
  FloatingWindow {
    id: window
    implicitWidth: 500
    implicitHeight: 100
    color: "black"

    Column {
      ProgressLine { id: line; width: 200; fraction: 0.5; slides: false }
      ProgressLine { id: unknown; width: 200; fraction: -1 }
    }
  }

  ProgressLine { id: windowless; width: 200; fraction: -1 }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(start)

  function start() {
    check(fill(line).visible && fill(line).width === 100, "half a line is half filled")
    check(Qt.colorEqual(fill(line).color, Commons.Color.accent), "in the accent, as work under way is")
    check(!line.sweeping && !piece(line).visible, "a share known has no piece sweeping")
    line.slides = true
    line.width = 400
    check(fill(line).width === 200, "a line made wider takes its fill with it at once")
    line.fraction = 1
    check(fill(line).width < 400, "a new share slides in")
    waiter.when(() => fill(line).width === 400, "and is there a moment later", () => {
      check(true, "and is there a moment later")
      line.slides = false
      line.fraction = 0.25
      check(fill(line).width === 100, "a line out of sight takes a new share at once")
      unknownSweeps()
    })
  }

  property real firstX: -1

  function unknownSweeps() {
    check(unknown.sweeping && !fill(unknown).visible, "a share not known has no fill, but a piece sweeping")
    waiter.when(() => piece(unknown).visible && piece(unknown).width > 0, "the piece is drawn", () => {
      firstX = piece(unknown).x
      waiter.when(() => piece(unknown).visible && Math.abs(piece(unknown).x - firstX) > 10, "and moves along the track", () => {
        check(true, "and moves along the track")
        const p = piece(unknown)
        check(Qt.colorEqual(p.color, Commons.Color.accent) && p.height === unknown.height, "in the fill's colour, the line's thickness")
        waiter.when(() => piece(unknown).visible && piece(unknown).x === 0 && piece(unknown).width < unknown._piece,
          "it comes in cut at the left end", () => {
            check(true, "it comes in cut at the left end")
            waiter.when(() => piece(unknown).visible && piece(unknown).x + piece(unknown).width === unknown.width
              && piece(unknown).width < unknown._piece, "and goes out cut at the right", stops)
          })
      })
    })
  }

  function stops() {
    check(true, "and goes out cut at the right")
    check(!windowless.sweeping, "a line in no window shown does not sweep")
    unknown.visible = false
    check(!unknown.sweeping, "nor one hidden")
    unknown.visible = true
    check(unknown.sweeping, "it sweeps again once shown")
    window.visible = false
    waiter.when(() => !unknown.sweeping, "a line whose window is hidden stops", () => {
      check(true, "a line whose window is hidden stops")
      window.visible = true
      waiter.when(() => unknown.sweeping, "and sweeps again once it is shown", () => {
        check(true, "and sweeps again once it is shown")
        unknown.fraction = 0.5
        check(!unknown.sweeping && !piece(unknown).visible && fill(unknown).visible, "a share made known stops the sweep")
        line.fraction = -1
        check(line.sweeping && !fill(line).visible, "and a line that stops knowing sweeps")
        console.log("DONE")
        Qt.quit()
      })
    })
  }
}
