import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons

// The window a Pill shows in, a little above the bottom of the screen
// (Bottom.foot), and goes with a fade. One that <pops> comes up from a little
// lower, and grows or shrinks to what it shows; another is there at once.
// Clicks and keys go past it.
PanelWindow {
  id: window
  contentItem { x: Style.nudge; y: Style.nudge }

  // The layer's namespace.
  property string name: ""
  property bool shown: false
  property bool pops: false
  property alias rowWidth: card.rowWidth
  readonly property alias pill: card
  default property alias content: card.content

  readonly property int rise: Style.space(12)
  readonly property int _moves: !pops ? 0 : shown ? Style.motion.enter : Style.motion.leave

  // The least size from <v> up that is a whole number of the screen's pixels,
  // as Qt would stretch any other to fill them. A scale is in 120ths
  // (wp_fractional_scale_v1), so one of any 120 sizes in a row is whole.
  function whole(v) {
    const r = devicePixelRatio > 0 ? devicePixelRatio : 1
    let n = Math.ceil(v)
    for (let i = 0; i < 120 && Math.abs(n * r - Math.round(n * r)) > 0.001; i++) n++
    return n
  }

  visible: shown || card.opacity > 0
  anchors.bottom: true
  margins.bottom: Bottom.foot - (implicitHeight - Math.ceil(card.fullHeight))
  // One room for every pill, the widest's: in a window that followed the
  // pill's size, Hyprland drew one pill into the size of the one before.
  implicitWidth: whole(Style.space(640))
  implicitHeight: whole(card.fullHeight + rise)
  color: "transparent"
  WlrLayershell.namespace: name
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
  exclusionMode: ExclusionMode.Ignore
  mask: Region {}

  Pill {
    id: card
    ratio: window.devicePixelRatio
    x: card.snap((window.width - card.fullWidth) / 2) + (card.fullWidth - card.width) / 2
    y: 0
    opacity: window.shown ? 1 : 0
    transform: Translate {
      y: window.shown || !window.pops ? 0 : window.rise
      Behavior on y { NumberAnimation { duration: window._moves; easing.type: Easing.OutCubic } }
    }

    Behavior on opacity {
      id: fade
      NumberAnimation { duration: fade.targetValue > 0 ? window._moves : Style.motion.leave; easing.type: Easing.OutCubic }
    }
    Behavior on width { NumberAnimation { duration: window._moves; easing.type: Easing.OutCubic } }
  }
}
