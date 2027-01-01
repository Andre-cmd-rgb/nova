import QtQuick
import qs.Commons

// What can be clicked: Button and PanelActionButton. With <tabStop> it is a
// Tab stop that Return, Enter and Space click, once however long they are
// held: a question the click opens is not to be answered by it. <hasCursor> is a panel's own
// cursor on it. <tooltipText> shows under the pointer, and names a control
// without words to a screen reader.
ControlFace {
  id: pressable

  property string iconText: ""
  property string tooltipText: ""
  property string fontFamily: Style.font.family
  property bool tabStop: false
  property bool hasCursor: false
  property bool bordered: false
  property int _role: Accessible.Button

  readonly property alias _pointer: pointer
  property int _buttons: Qt.LeftButton
  // The pointer's clicks count from then on, in Date.now()'s time.
  property real _heedsFrom: 0
  // The ring is for the keyboard: a click gives the focus without it.
  property bool _byPointer: false
  readonly property bool _ringed: tabStop && activeFocus && !_byPointer

  signal clicked()
  signal hovered(bool isHovered)

  fade: Style.motion.quick
  activeFocusOnTab: tabStop
  opacity: enabled ? 1 : Style.disabledOpacity
  onActiveFocusChanged: if (!activeFocus) _byPointer = false

  Accessible.role: _role
  Accessible.name: tooltipText
  Accessible.focusable: tabStop
  Accessible.focused: hasCursor
  Accessible.onPressAction: clicked()

  // Taken though it is no Tab stop: a key meant to click this must not reach
  // what is behind it.
  Keys.onPressed: event => {
    _byPointer = false
    if (![Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space].includes(event.key)) return
    event.accepted = true
    if (tabStop && !event.isAutoRepeat) clicked()
  }

  MouseArea {
    id: pointer
    anchors.fill: parent
    hoverEnabled: true
    enabled: pressable.enabled
    acceptedButtons: pressable._buttons
    cursorShape: Qt.PointingHandCursor
    onClicked: mouse => {
      if (pressable.tabStop) {
        pressable._byPointer = true
        pressable.forceActiveFocus()
      }
      if (mouse.button !== Qt.RightButton && Date.now() >= pressable._heedsFrom) pressable.clicked()
    }
  }

  PanelToolTip {
    visible: pressable.tooltipText !== "" && pointer.containsMouse
    text: pressable.tooltipText
    fontFamily: pressable.fontFamily
  }
}
