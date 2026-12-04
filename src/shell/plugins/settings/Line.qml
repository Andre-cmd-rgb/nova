import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A label on the left, a control on the right: a row of settings. In a
// Section's framed group it is one of its rows: it pads itself inside the
// frame, and is never less tall than a control and a little room above and
// below it. <joined> leaves out the hairline that would part it from the
// row before. Before the label, an app's <icon> (an image's source:
// shell.appLibrary's iconSource()); where there is none or it cannot be
// drawn, an <app> row shows the app's initial instead (Ui/RowIcon.qml), and
// another row nothing.
//
// The words keep the room they need on one line, up to a share of a narrow
// window's: a control too wide to leave them that much (the displays' seven
// scales, in Settings at its narrowest) goes under them, at the right, so
// that "Looks like 2400 × 1500" is never broken in two. Past that share, a
// label too long is cut short with an ellipsis, and a caption wraps.
//
// The control is what shows of it: one hidden takes no room, so that of two
// that stand in for each other ("Make Default", or "Yes" once it is), the
// one shown stands at the right.
Item {
  id: line
  property string label: ""
  property string detail: ""
  property bool joined: false
  property string icon: ""
  // The row a search in Settings opened, lit a moment: its group hides the
  // hairlines next to it (Section.qml). Settings' search alone sets it; a
  // page that lights a row of its own says so with a `lit` of its own.
  property bool found: false
  // An app's row: where its icon is none or will not draw, the app's
  // initial on a tile in its place, so that a list's apps line up.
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
  implicitHeight: (_under ? Math.max(labels.implicitHeight, picture.shown ? picture.height : 0) + Style.spacing.md + slot.height
    : Math.max(_grouped ? Style.spacing.controlHeight : 0, labels.implicitHeight, slot.height, picture.shown ? picture.height : 0)) + 2 * _padY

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

  // How far what shows of the control reaches, across or down: childrenRect
  // counts a hidden child too.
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
    y: line._under ? labels.y + labels.height + Style.spacing.md : (line.height - height) / 2
    width: line._reach(true)
    height: line._reach(false)
  }
}
