import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons

// The window a pill (Ui/Pill.qml) shows in, a little above the bottom of the
// screen: the dictation's, the OSD's cards. Every pill is set in it alike,
// at its top, in its middle to the screen's whole pixel, the window as wide
// as the widest pill and Bottom.foot below the pill's lower edge, so that
// two pills of one size land on the same pixels at any scale, their edges
// on whole pixels of the screen's. The dictation's pill
// once sat 12 px down a taller window of its own: at the P1's scale of 1.6
// its edges fell between pixels, and it came out a pixel taller than the
// volume's card, its corners and frame softer and wider.
//
// What it shows goes in the pill; <pill> is the pill, for its sizes. A pill
// that <pops> comes up scaled down and from a little lower, goes with a
// fade, and grows or shrinks to what it shows (the window has room below
// it for that); one that does not is there and gone at once, as the
// window is shown and hidden. Visual only: clicks go through it to what is
// under it, and the keyboard stays where it was.
PanelWindow {
  id: window

  // The layer's namespace: Hyprland's rules and binds name it.
  property string name: ""
  // Whether the pill is up.
  property bool shown: false
  property bool pops: false
  property alias rowWidth: card.rowWidth
  readonly property alias pill: card
  default property alias content: card.content

  // How far a pill rises as it comes up.
  readonly property int rise: Style.space(10)

  visible: shown || card.opacity > 0
  anchors.bottom: true
  // Bottom.foot below the pill, whatever room is under it.
  margins.bottom: Bottom.foot - (implicitHeight - Math.ceil(card.fullHeight))
  // Room for the widest pill: words cut short at its wordsMax, an icon
  // and a hint beside them. One room for all, which never changes: a window
  // that took each pill's size made Hyprland draw a pill into the size of
  // the one before it, its edge smeared over the rest.
  implicitWidth: whole(Style.space(640))
  implicitHeight: whole(card.fullHeight + rise)

  // The least size from <v> up that is a whole number of the screen's
  // pixels. Qt draws a window into as many pixels as its size times the
  // scale, rounded, and stretches the drawing to fill them: at 1.6 a
  // window 64 tall is 102.4 of the screen's, drawn into 102, and the pill's
  // lower edge in it fell between two pixels however the pill was set. A
  // scale is a number of 120ths (wp_fractional_scale_v1), so that one of
  // any 120 sizes in a row is whole.
  function whole(v) {
    const r = devicePixelRatio > 0 ? devicePixelRatio : 1
    let n = Math.ceil(v)
    for (let i = 0; i < 120 && Math.abs(n * r - Math.round(n * r)) > 0.001; i++) n++
    return n
  }
  color: "transparent"
  WlrLayershell.namespace: name
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
  exclusionMode: ExclusionMode.Ignore
  mask: Region {}

  Pill {
    id: card
    ratio: window.devicePixelRatio
    // In the middle at its full width; while its width changes, about the
    // same middle, which the row in it keeps to (Pill.qml).
    x: card.snap((window.width - card.fullWidth) / 2) + (card.fullWidth - card.width) / 2
    y: 0
    opacity: window.shown ? 1 : 0
    scale: window.shown || !window.pops ? 1 : 0.88
    transform: Translate {
      y: window.shown || !window.pops ? 0 : window.rise
      Behavior on y {
        enabled: window.pops
        NumberAnimation { duration: Style.motion.pop; easing.type: Easing.OutCubic }
      }
    }

    Behavior on opacity {
      enabled: window.pops
      NumberAnimation { duration: Style.motion.quick; easing.type: Easing.OutCubic }
    }
    Behavior on scale {
      enabled: window.pops
      NumberAnimation { duration: Style.motion.pop; easing.type: Easing.OutBack }
    }
    // The row keeps its own width while the pill grows or shrinks to it,
    // and the pill clips it rather than spill it during the change.
    Behavior on width {
      enabled: window.pops
      NumberAnimation { duration: Style.motion.pop; easing.type: Easing.OutCubic }
    }
  }
}
