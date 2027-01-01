import QtQuick

// When a monitor moves in the layout (undocking), Hyprland leaves a layer surface
// that is mapped where it was, at the old offset or off the screen. This watches
// the screen of <window> and, once it is still, sets <remapping> for a moment,
// which the window folds into its visible binding. A window that reads something
// for its first frame says when it is <ready>; it is waited for a second at
// most.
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
