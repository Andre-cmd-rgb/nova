import QtQuick
import qs.Commons
import qs.Commons as Commons

// A switch without words: a track, in the accent while on, and a knob. Toggle
// has one at the end of its row, a panel's header can have one alone.
//
// It keeps no state: <checked> is bound to what it shows, and the caller
// changes that on toggled(). While <busy> a click does nothing. Where the row
// round it takes the click (<pressable> false), it is only a picture.
// <size> is the track's height.
Item {
  id: toggle

  property bool checked: false
  property bool busy: false
  property bool pressable: true
  property bool hasCursor: false
  property string name: ""
  property int ringGap: Style.spacing.xs
  property int size: Style.space(20)
  property color foreground: Commons.Color.foreground

  readonly property alias containsMouse: hand.containsMouse
  readonly property bool _round: Style.cornerRadius > 0
  readonly property int _ring: pressable ? ringGap : 0
  readonly property int _inset: Math.max(2, Math.round(size * 0.15))

  signal toggled()
  signal hovered(bool isHovered)

  implicitWidth: Math.round(size * 1.8) + 2 * _ring
  implicitHeight: size + 2 * _ring
  activeFocusOnTab: pressable
  opacity: enabled || !pressable ? 1 : Style.disabledOpacity

  Accessible.ignored: !pressable
  Accessible.role: Accessible.CheckBox
  Accessible.name: name
  Accessible.checkable: true
  Accessible.checked: checked
  Accessible.focusable: pressable
  Accessible.focused: hasCursor
  Accessible.onToggleAction: _press()
  Accessible.onPressAction: _press()

  function _press() { if (!busy) toggled() }

  Keys.onPressed: event => {
    if (!pressable || ![Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space].includes(event.key)) return
    event.accepted = true
    if (!event.isAutoRepeat) _press()
  }

  ControlFace {
    anchors.fill: parent
    visible: toggle.pressable && (toggle.hasCursor || toggle.containsMouse || toggle.activeFocus)
    radius: toggle._round ? height / 2 : 0
    tint: toggle.foreground
    edgeState: toggle.activeFocus ? "focus" : "hover-cursor"
  }

  Rectangle {
    id: track
    anchors.centerIn: parent
    width: Math.round(toggle.size * 1.8)
    height: toggle.size
    radius: toggle._round ? height / 2 : 0
    color: toggle.checked ? Commons.Color.accent : Style.normalFillFor(toggle.foreground)
    border.width: toggle.checked ? 0 : Style.normalBorderWidth
    border.color: Style.normalBorderFor(toggle.foreground)

    Behavior on color { ColorAnimation { duration: Style.motion.quick } }

    Rectangle {
      width: height
      height: toggle.size - 2 * toggle._inset
      radius: toggle._round ? height / 2 : 0
      y: toggle._inset
      x: toggle.checked ? track.width - width - toggle._inset : toggle._inset
      color: toggle.checked ? Commons.Color.background : Util.alpha(toggle.foreground, 0.7)

      Behavior on x { NumberAnimation { duration: Style.motion.quick; easing.type: Easing.OutCubic } }
      Behavior on color { ColorAnimation { duration: Style.motion.quick } }
    }
  }

  MouseArea {
    id: hand
    anchors.fill: parent
    enabled: toggle.pressable && toggle.enabled
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    onContainsMouseChanged: toggle.hovered(containsMouse)
    onClicked: toggle._press()
  }
}
