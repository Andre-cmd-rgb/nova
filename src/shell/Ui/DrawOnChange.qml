import QtQuick

// A window whose picture stands still, drawn again only when it changes.
//
// Qt's threaded render loop asks every window of the shell for a frame when
// an animation starts in any of them (QSGThreadedRenderLoop::
// animationStarted), and Qt Quick draws each frame it is asked for, changed
// or not. For the background and the bar's shade, layers under the windows,
// each new buffer has Hyprland blur the whole screen again for the windows
// seen through and compose all of it again: at 3840x2400 on an Intel iGPU,
// a frame of 28 to 67 ms at the start of every animation of the shell, a
// menu, a panel, a fade on the bar.
//
// With its updates off (Quickshell's updatesEnabled) a window keeps its
// buffer and Qt drops those requests. They go off once the frame with the
// last change of <content> is on screen: the first frame Qt syncs after the
// change (afterAnimating, on this thread, just before the sync) has been
// swapped (frameSwapped). They come back on, with a frame of all that
// changed meanwhile, at each change, while <busy>, and when the window is
// resized, rescaled or moved to another screen, or Qt stops drawing it (the
// compositor stopped asking for frames: a frame then when it asks again).
// A frame Qt gives up is never swapped, and one given up before its sync
// (no size yet, or its start failed) never had the change: after a second
// with nothing swapped while only that frame is awaited, the window is drawn
// again, as after a change.
//
// With only one window of the shell shown to the compositor, Qt would
// advance every animation of the shell in that window's frames alone
// (QSGThreadedRenderLoop::startOrStopAnimationTimer), and its timers with
// them while an animation runs; a still window draws none, and all of them
// would stop. Ui/AnimationClock keeps two windows shown that never draw, so
// that Qt always counts more than one and runs a clock of its own.
//
// While not <ready> (what it is to show is still being read), the window
// draws nothing and keeps the buffer it has: no frame without its picture;
// a frame is asked for once it is. A window being hidden, or not mapped,
// has its updates on whatever it shows. Qt draws a window's first frame as
// it is mapped, its updates on or not: so it is mapped only once <ready>,
// or after a second all the same, as what it shows may never be read (a
// background that is a pipe, or on a mount that hangs): a desktop with an
// old frame or none beats no desktop. That frame, drawn without it, does
// not count as the change's: read at last, it is drawn then. What is ready
// before the window is made has to be there still once it is, for that
// first frame to have it: Qt reads a picture again for a window whose ratio
// is not the one it read it for (the highest of all screens', without a
// window), and one not held meanwhile (Image's retainWhileLoading) leaves
// the frame without it (Background's Desktop holds it, and reads it at the
// screen's ratio before the window is made). That read sets <ready> again,
// so the window is mapped a turn after <ready>, not as <ready> is set:
// mapping makes the window, and <ready> would be set again while it is
// being set (a binding loop).
//
// The window shows while <shown>: its visible binds to <mapped>, which goes
// true a turn after <ready> while <shown> (at once as <shown> comes with
// <ready> already set), or once <shown> for a second without it; and false
// a turn after <shown> goes, once updates are on again. Hidden with its
// updates off, a window keeps its render thread's swapchain for the surface
// that hiding destroys, and draws into nothing when shown again: a black
// desktop until the shell restarts.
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

  // A change not yet synced into a frame, and the frame that takes the last
  // one: syncs and swaps are counted alike, one of each a frame.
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

  function changed() {
    dirty = true
    // A frame for it, once its updates are on: a change that moves nothing
    // in the window (busy over, a picture let go and read again) asks for
    // none, and the window would wait with its updates on.
    Qt.callLater(gate.ask)
  }
  function ask() {
    if (gate.dirty && gate.backing && gate.window.updatesEnabled) gate.backing.update()
  }

  // No frame is on its way: what was synced counted as shown, and the
  // window drawn again.
  function resync() {
    swaps = syncs
    changed()
  }

  onContentChanged: changed()
  onReadyChanged: {
    if (ready) Qt.callLater(gate.ask)
    Qt.callLater(gate.map)
  }
  onBusyChanged: changed()
  onShownChanged: {
    changed()
    if (shown) map()
    else Qt.callLater(function () { if (!gate.shown) gate.mapped = false })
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
      // A frame without the picture (the first, as the window is mapped
      // before it is read) is not the change's: once it is read, it is
      // drawn.
      if (!gate.dirty || !gate.ready) return
      gate.dirty = false
      gate.owed = gate.syncs
    }
    function onFrameSwapped() { gate.swaps++ }
    function onSceneGraphAboutToStop() { gate.resync() }
    function onSceneGraphInvalidated() { gate.resync() }
  }

  // Shown and not ready for a second: mapped all the same.
  Timer {
    interval: 1000
    running: gate.shown && !gate.mapped && !gate.ready
    onTriggered: gate.mapped = true
  }

  // The frame awaited for a second: given up by Qt. A Timer runs on Qt's
  // animation clock, and starting it, as starting an animation, asks every
  // window of the shell for a frame (QSGThreadedRenderLoop::
  // animationStarted): for each change of the background or the shade, a
  // frame of every other window shown that is not still. Accepted: it comes
  // only with a change, never at rest, and a clock of the system's in its
  // place would wake the shell on its own.
  Timer {
    id: settle
    interval: 1000
    running: gate.settled && gate.swaps < gate.owed
    onTriggered: gate.resync()
  }
}
