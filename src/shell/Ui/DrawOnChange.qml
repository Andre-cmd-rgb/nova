import QtQuick

// A window whose picture stands still, drawn again only when it changes.
//
// Qt asks every window of the shell for a frame as an animation starts in any
// of them, and for a layer under the windows each frame has Hyprland blur and
// compose the whole screen again: 28 to 67 ms at 3840x2400 on an Intel iGPU.
// So the window's updates are off (Quickshell's updatesEnabled) from the
// moment the frame with the last change is on screen: the first frame synced
// after it (afterAnimating) has been swapped (frameSwapped).
//
// The window's visible binds to <mapped>. It is mapped once <shown> and
// <ready>, or after a second all the same, as what it shows may never be read,
// and unmapped a turn after <shown> goes, with its updates on again: hidden
// with them off, it would draw into nothing when it is shown again.
//
// Ui/AnimationClock keeps the shell's animations going while nothing else
// is drawn.
Item {
  id: gate

  // The PanelWindow.
  required property var window
  // Whether the window is to be shown.
  property bool shown: true
  // For the window's visible.
  property bool mapped: false
  // What the window shows: each change draws it again.
  property var content
  // Drawing goes on meanwhile: an animation, an image being read.
  property bool busy: false
  // What the window shows is there to draw.
  property bool ready: true

  // A change not yet in a frame; the frames synced and swapped; and the one
  // that has the last change.
  property bool dirty: true
  property int syncs: 0
  property int swaps: 0
  property int owed: 1

  readonly property bool settled: shown && mapped && !busy && !dirty
  readonly property bool still: settled && swaps >= owed
  readonly property var backing: Window.window

  visible: false

  function map() {
    if (gate.shown && gate.ready && !gate.mapped) gate.mapped = true
  }
  function unmap() {
    if (!gate.shown) gate.mapped = false
  }

  function changed() {
    dirty = true
    // Once its updates are on. A change that moves nothing asks for no frame
    // of its own.
    Qt.callLater(gate.ask)
  }
  function ask() {
    if (gate.dirty && gate.backing && gate.window.updatesEnabled) gate.backing.update()
  }

  // No frame is on its way any more: it is drawn again.
  function resync() {
    swaps = syncs
    changed()
  }

  onContentChanged: changed()
  // A turn later: mapped at once, the window could change what <ready> is
  // being worked out from.
  onReadyChanged: {
    if (!ready) return
    Qt.callLater(gate.ask)
    Qt.callLater(gate.map)
  }
  onBusyChanged: changed()
  onShownChanged: {
    changed()
    if (shown) map()
    else Qt.callLater(gate.unmap) // by name, or it runs for a window that is gone
  }
  Component.onCompleted: map()
  onBackingChanged: {
    syncs = 0
    swaps = 0
    owed = 1
    changed()
  }

  Binding {
    target: gate.window
    property: "updatesEnabled"
    value: !gate.still && (gate.ready || !gate.shown || !gate.mapped)
  }

  Connections {
    target: gate.window
    function onWidthChanged() { gate.changed() }
    function onHeightChanged() { gate.changed() }
    function onDevicePixelRatioChanged() { gate.changed() }
    function onScreenChanged() { gate.changed() }
    function onBackingWindowVisibleChanged() { gate.changed() }
  }

  Connections {
    target: gate.backing
    function onAfterAnimating() {
      gate.syncs++
      // The first frame of a window mapped before it is ready has no change.
      if (!gate.dirty || !gate.ready) return
      // In this order, or it is still for a moment before the frame is there.
      gate.owed = gate.syncs
      gate.dirty = false
    }
    function onFrameSwapped() { gate.swaps++ }
    function onSceneGraphAboutToStop() { gate.resync() }
    function onSceneGraphInvalidated() { gate.resync() }
  }

  Timer {
    interval: 1000
    running: gate.shown && !gate.mapped && !gate.ready
    onTriggered: gate.mapped = true
  }

  // A frame that Qt gave up.
  Timer {
    id: settle
    interval: 1000
    running: gate.settled && gate.swaps < gate.owed
    onTriggered: gate.resync()
  }

  // A change that no frame takes. Hidden by a window for a while, Qt can hold
  // a request for a frame that it never delivers, and drops every later one;
  // a window mapped anew is always drawn.
  Timer {
    interval: 1000
    running: gate.shown && gate.mapped && gate.ready && gate.dirty && !gate.busy
    onTriggered: {
      gate.mapped = false
      Qt.callLater(gate.map)
    }
  }
}
