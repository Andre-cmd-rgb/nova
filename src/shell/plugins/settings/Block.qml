import QtQuick
import qs.Commons

// A row of a Section's group that is not a label and a control: what goes
// across the whole row (the last words dictated, a device's firmware with
// its summary and progress, the theme's swatches), one piece under another,
// padded inside the frame as a Line is. <joined> leaves out the hairline
// that would part it from the row before (a download's progress under its
// row).
Item {
  id: block
  property bool joined: false
  // The row a search in Settings opened, lit a moment: its group hides the
  // hairlines next to it (Section.qml). Settings' search alone sets it; a
  // page that lights a row of its own says so with a `lit` of its own.
  property bool found: false
  property alias spacing: pieces.spacing
  default property alias content: pieces.data

  readonly property bool settingsRow: true
  readonly property bool _grouped: parent ? parent.groupRows === true : false
  readonly property real _padX: _grouped ? Style.spacing.rowPaddingX : 0
  readonly property real _padY: _grouped ? Style.spacing.md : 0

  width: parent ? parent.width : 0
  implicitHeight: (joined ? 0 : _padY) + pieces.implicitHeight + _padY

  Column {
    id: pieces
    x: block._padX
    y: block.joined ? 0 : block._padY
    width: Math.max(0, block.width - 2 * block._padX)
    spacing: Style.space(4)
  }
}
