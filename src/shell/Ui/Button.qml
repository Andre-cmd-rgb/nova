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
  readonly property color _ink: primary ? Commons.Color.background : !danger ? foreground
    : Commons.Color.readable(Commons.Color.urgent, Qt.tint(Commons.Color.background, Style.fill(fillState, Commons.Color.urgent)))

  // The accent, a shade off: towards the page's colour where the words, which
  // are in it, still read on that, else away from it.
  function _shaded(share) {
    const page = Commons.Color.background
    if (Util.contrast(accent, page) >= 8) return Qt.tint(accent, Qt.alpha(page, share))
    const away = Util.luminance(accent) > Util.luminance(page) ? 1 : 0
    return Qt.tint(accent, Qt.rgba(away, away, away, share))
  }

  tint: danger ? Commons.Color.urgent : foreground
  restColor: primary ? _shaded(_pointer.pressed ? 0.25 : hot ? 0.12 : 0) : "transparent"
  fillState: primary ? "" : _pointer.pressed ? "pressed" : hot || _ringed ? "hover-cursor" : selected || lit ? "selected" : bordered ? "normal" : ""
  edgeState: _ringed ? "focus" : ""

  padX: Style.spacing.controlPaddingX
  readonly property real _iconRoom: icon.visible ? icon.implicitWidth + (label.visible ? words.spacing : 0) : 0
  implicitWidth: Style.onGrid(Math.max(implicitHeight, _iconRoom + (label.visible ? label.implicitWidth : 0) + 2 * padX))
  implicitHeight: Math.max(Style.spacing.controlHeight, words.implicitHeight + 2 * Style.spacing.xs)

  // What deletes asks first, often in the same place: a double click is not to
  // answer that.
  function _arrive() { if (danger) _heedsFrom = Date.now() + Qt.styleHints.mouseDoubleClickInterval }
  onDangerChanged: _arrive()
  onTextChanged: _arrive()
  onVisibleChanged: _arrive()

  _buttons: Qt.LeftButton | Qt.RightButton
  Accessible.name: text || tooltipText
  Accessible.checkable: _role === Accessible.RadioButton
  Accessible.checked: selected

  // A primary's ring is set inside it, as one in the accent would not show.
  Rectangle {
    anchors.fill: parent
    anchors.margins: Style.focusBorderWidth
    visible: button.primary && button._ringed
    radius: Math.max(0, button.radius - anchors.margins)
    color: "transparent"
    border.width: Style.focusBorderWidth
    border.color: Commons.Color.background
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
      font.family: button.fontFamily === Style.font.family ? Style.font.words : button.fontFamily
      font.pixelSize: button.fontSize
      font.weight: button.selected || button.primary ? Font.DemiBold : Font.Medium
    }
  }

  HoverHandler { onHoveredChanged: button.hovered(hovered) }
}
