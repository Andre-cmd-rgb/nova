import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A label on the left, with a <detail> under it, and a control on the right:
// a row of settings. In a Section it pads itself inside the frame, and
// <joined> leaves out the hairline that would part it from the row before.
// An <icon> goes before the label; an <app> row without one shows the app's
// initial (Ui/RowIcon.qml).
//
// The words keep the room they need on one line, up to a share of the row: a
// control too wide to leave them that goes under them, at the right.
Item {
  id: line
  property string label: ""
  property string detail: ""
  property bool joined: false
  // Lit by a search that opened it (Section.qml).
  property bool found: false
  property string icon: ""
  property bool app: false
  default property alias control: slot.data

  readonly property bool settingsRow: true
  readonly property bool _grouped: parent ? parent.groupRows === true : false
  readonly property real _padX: _grouped ? Style.spacing.rowPaddingX : 0
  readonly property real _padY: _grouped ? Style.spacing.md : 0
  // Where its words start, past the icon, and the hairline over it
  // (Section.qml).
  readonly property real textX: _padX + picture.room
  readonly property real _gap: Style.space(16)
  // The room the words want: their width on one line, up to the share.
  readonly property real _wordsWant: Math.min(Style.space(220),
    Math.ceil(Math.max(labelWidth.advanceWidth, detail.length > 0 ? detailWidth.advanceWidth : 0)))
  readonly property bool _under: slot.width > 0 && width - 2 * _padX - picture.room - slot.width - _gap < _wordsWant

  width: parent ? parent.width : 0
  readonly property real _head: Math.max(labels.implicitHeight, picture.shown ? picture.height : 0)
  implicitHeight: (_under ? _head + Style.spacing.md + slot.height : Math.max(_grouped ? Style.spacing.controlHeight : 0, _head, slot.height)) + 2 * _padY

  TextMetrics { id: labelWidth; text: line.label; font: labelText.font }
  TextMetrics { id: detailWidth; text: line.detail; font: detailText.font }

  RowIcon {
    id: picture
    source: line.icon
    name: line.app ? line.label : ""
    x: line._padX
    anchors.verticalCenter: labels.verticalCenter
  }

  Column {
    id: labels
    x: line.textX
    y: line._under ? line._padY + (line._head - height) / 2 : (line.height - height) / 2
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

  // childrenRect counts a hidden child too.
  function _reach(across) {
    var most = 0
    for (var i = 0; i < slot.children.length; i++) {
      var c = slot.children[i]
      if (c.visible) most = Math.max(most, across ? c.x + c.width : c.y + c.height)
    }
    return most
  }

  Item {
    id: slot
    x: line.width - line._padX - width
    y: line._under ? line._padY + line._head + Style.spacing.md : (line.height - height) / 2
    width: line._reach(true)
    height: line._reach(false)
  }
}
