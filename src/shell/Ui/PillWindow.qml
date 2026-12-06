import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons

// The window a pill (Ui/Pill.qml) shows in, a little above the bottom of the
// screen: the dictation's, the OSD's cards. Every pill is set in it alike,
// at its top, in its middle to the whole pixel, the window as wide as the
// widest pill and Bottom.foot below the pill's lower edge, so that two pills
// of one size land on the same pixels at any scale. The dictation's pill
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
  margins.bottom: Bottom.foot - rise
  // Room for the widest pill: words cut short at its wordsMax, an icon
  // and a hint beside them. One room for all, which never changes: a window
  // that took each pill's size made Hyprland draw a pill into the size of
  // the one before it, its edge smeared over the rest.
  implicitWidth: Style.space(640)
  implicitHeight: Math.ceil(card.fullHeight) + rise
  color: "transparent"
  WlrLayershell.namespace: name
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
  exclusionMode: ExclusionMode.Ignore
  mask: Region {}

  Pill {
    id: card
    x: Math.round((window.width - width) / 2)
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
