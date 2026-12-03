import QtQuick
import qs.Commons
import qs.Commons as Commons

// A label on the left, a control on the right: a row of settings. In a
// Section's framed group it is one of its rows: it pads itself inside the
// frame, and is never less tall than a control and a little room above and
// below it. <joined> leaves out the hairline that would part it from the
// row before.
//
// The words keep the room they need on one line, up to a share of a narrow
// window's: a control too wide to leave them that much (the displays' seven
// scales, in Settings at its narrowest) goes under them, at the right, so
// that "Looks like 2400 × 1500" is never broken in two. Longer words wrap.
Item {
  id: line
  property string label: ""
  property string detail: ""
  property bool joined: false
  default property alias control: slot.data

  readonly property bool settingsRow: true
  readonly property bool _grouped: parent ? parent.groupRows === true : false
  readonly property real _padX: _grouped ? Style.spacing.rowPaddingX : 0
  readonly property real _padY: _grouped ? Style.spacing.md : 0
  readonly property real _gap: Style.space(16)
  // The room the words want: their width on one line, up to the share.
  readonly property real _wordsWant: Math.min(Style.space(220),
    Math.ceil(Math.max(labelWidth.advanceWidth, detail.length > 0 ? detailWidth.advanceWidth : 0)))
  readonly property bool _under: slot.width > 0 && width - 2 * _padX - slot.width - _gap < _wordsWant

  width: parent ? parent.width : 0
  implicitHeight: (_under ? labels.implicitHeight + Style.spacing.md + slot.height
    : Math.max(_grouped ? Style.spacing.controlHeight : 0, labels.implicitHeight, slot.height)) + 2 * _padY

  TextMetrics { id: labelWidth; text: line.label; font: labelText.font }
  TextMetrics { id: detailWidth; text: line.detail; font: detailText.font }

  Column {
    id: labels
    x: line._padX
    y: line._under ? line._padY : (line.height - height) / 2
    width: Math.max(0, (line._under ? line.width - line._padX : slot.x - line._gap) - x)
    spacing: Style.space(2)
    Text {
      id: labelText
      width: parent.width
      text: line.label
      color: Commons.Color.foreground
      font.family: Style.font.family
      font.pixelSize: Style.font.body
      elide: Text.ElideRight
      textFormat: Text.PlainText
    }
    Caption {
      id: detailText
      width: parent.width
      text: line.detail
      visible: text.length > 0
    }
  }

  Item {
    id: slot
    x: line.width - line._padX - width
    y: line._under ? labels.y + labels.height + Style.spacing.md : (line.height - height) / 2
    width: childrenRect.width
    height: childrenRect.height
  }
}
