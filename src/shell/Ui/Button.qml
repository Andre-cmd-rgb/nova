import QtQuick
import qs.Commons
import qs.Commons as Commons

// The button: words, an icon, or both. <selected> is the chosen one of a row
// (filled, its words bold), <lit> only filled. <primary> is the one thing a
// page or a sheet is for, in the accent, at most one in sight; <danger>
// deletes or cannot be undone, in the urgent colour.
Pressable {
  id: button

  property string text: ""
  property bool selected: false
  property bool lit: false
  property bool primary: false
  property bool danger: false
  property color foreground: Commons.Color.foreground
  property color accent: Commons.Color.accent
  property real fontSize: Style.font.body
  property real iconSize: Style.font.icon

  readonly property bool hot: _pointer.containsMouse || hasCursor
  readonly property color _ink: primary ? Commons.Color.background : danger ? Commons.Color.urgent : foreground

  tint: danger ? Commons.Color.urgent : foreground
  restColor: primary ? accent : "transparent"
  fillState: primary ? "" : _pointer.pressed ? "pressed" : hot || _ringed ? "hover-cursor" : selected || lit ? "selected" : ""
  edgeState: _ringed ? "focus" : primary ? "" : hot ? "hover-cursor" : bordered && !selected ? "normal" : ""

  padX: Style.spacing.controlPaddingX
  readonly property real _iconRoom: icon.visible ? icon.implicitWidth + (label.visible ? words.spacing : 0) : 0
  implicitWidth: Math.max(implicitHeight, _iconRoom + (label.visible ? label.implicitWidth : 0) + 2 * padX)
  implicitHeight: Math.max(Style.spacing.controlHeight, words.implicitHeight + 2 * Style.spacing.xs)

  _buttons: Qt.LeftButton | Qt.RightButton
  Accessible.name: text || tooltipText
  Accessible.checkable: _role === Accessible.RadioButton
  Accessible.checked: selected

  // The accent, a shade off under the pointer; its ring is set inside it, as
  // one in the accent would not show.
  Rectangle {
    anchors.fill: parent
    visible: button.primary
    radius: button.radius
    color: Qt.alpha(Commons.Color.background, button._pointer.pressed ? 0.25 : button.hot ? 0.12 : 0)

    Rectangle {
      anchors.fill: parent
      anchors.margins: Style.focusBorderWidth
      visible: button._ringed
      radius: Math.max(0, button.radius - anchors.margins)
      color: "transparent"
      border.width: Style.focusBorderWidth
      border.color: Commons.Color.background
    }
  }

  Row {
    id: words
    anchors.centerIn: parent
    spacing: Style.spacing.controlGap

    Text {
      id: icon
      anchors.verticalCenter: parent.verticalCenter
      visible: text !== ""
      text: button.iconText
      textFormat: Text.PlainText
      color: button._ink
      font.family: button.fontFamily
      font.pixelSize: button.iconSize
    }

    // A button held narrower than its words cuts them short.
    Text {
      id: label
      anchors.verticalCenter: parent.verticalCenter
      width: Math.min(implicitWidth, Math.max(0, button.width - 2 * Style.spacing.xs - button._iconRoom))
      visible: text !== ""
      text: button.text
      textFormat: Text.PlainText
      elide: Text.ElideRight
      color: button._ink
      font.family: button.fontFamily
      font.pixelSize: button.fontSize
      font.bold: button.selected || button.primary
    }
  }

  HoverHandler { onHoveredChanged: button.hovered(hovered) }
}
