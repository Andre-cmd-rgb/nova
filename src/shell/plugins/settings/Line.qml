import QtQuick
import qs.Commons
import qs.Commons as Commons

// A label on the left, a control on the right: a row of settings. In a
// Section's framed group it is one of its rows: it pads itself inside the
// frame, and is never less tall than a control and a little room above and
// below it. <joined> leaves out the hairline that would part it from the
// row before.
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

  width: parent ? parent.width : 0
  implicitHeight: Math.max(_grouped ? Style.spacing.controlHeight : 0, labels.implicitHeight, slot.height) + 2 * _padY

  Column {
    id: labels
    x: line._padX
    y: (line.height - height) / 2
    width: Math.max(0, slot.x - line._gap - x)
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
    y: (line.height - height) / 2
    width: childrenRect.width
    height: childrenRect.height
  }
}
