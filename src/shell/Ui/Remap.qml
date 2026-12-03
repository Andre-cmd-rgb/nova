import QtQuick

// When a monitor moves in the layout (undocking turns the laptop's panel
// off, and the external monitor slides to x=0), Hyprland leaves a layer
// surface that is already mapped where it was: the bar and the background
// stay at the old offset, or off the screen, until they are mapped again.
// This watches the screen of <window> and, once it has stopped moving,
// sets <remapping> for a moment; the window folds it into its visible
// binding (visible: shown && !remap.remapping) and is mapped afresh where
// the monitor now is. A window that reads what it shows for that frame
// (the background's picture, from the screen's first move) says when it is
// <ready>: it is unmapped only then, or after a second at most, and mapped
// again whether it is ready or not (Ui/DrawOnChange maps it a second later
// at most): left at the old offset, or off the screen, it would show
// nothing where the monitor now is.
Item {
  id: remap

  required property var window
  property bool ready: true
  property bool remapping: false
  // Still, and to be mapped again once ready.
  property bool due: false
  // From the screen's first move until it is mapped again: a window that
  // has something to read for its first frame reads it meanwhile.
  readonly property bool pending: still.running || due || remapping

  function remapIfReady() {
    if (!due || !(ready || !waiting.running)) return
    due = false
    remapping = true
  }

  function moved() {
    due = false
    still.restart()
  }

  onReadyChanged: remapIfReady()

  visible: false

  Connections {
    target: remap.window ? remap.window.screen : null
    function onXChanged() { remap.moved() }
    function onYChanged() { remap.moved() }
  }

  // A change of layout can move a monitor more than once: one remap, once
  // it has been still for a fifth of a second.
  Timer {
    id: still
    interval: 200
    onTriggered: {
      remap.due = true
      waiting.restart()
      remap.remapIfReady()
    }
  }

  // Not ready in a second (what it reads cannot be read, or hangs): unmapped
  // all the same, to be mapped again where the monitor is.
  Timer {
    id: waiting
    interval: 1000
    onTriggered: remap.remapIfReady()
  }

  // Unmapped long enough for the compositor to see the unmap before the
  // map, rather than folding the two into nothing.
  Timer {
    interval: 50
    running: remap.remapping
    onTriggered: remap.remapping = false
  }
}
