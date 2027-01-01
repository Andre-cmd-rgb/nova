import QtQuick
import qs.Commons

// A row of a Section that is not a label and a control: what goes across the
// whole of it, one piece under another, padded as a ListRow is. <joined> leaves
// out the hairline that would part it from the row before.
Item {
  id: block
  property bool joined: false
  property bool found: false
  property alias spacing: pieces.spacing
  default property alias content: pieces.data

  readonly property bool settingsRow: true
  readonly property bool _grouped: parent ? parent.groupRows === true : false
  readonly property real _padX: _grouped ? Style.spacing.rowPaddingX : 0
  readonly property real _padY: _grouped ? Style.spacing.md : 0

  width: parent ? parent.width : 0
  implicitHeight: Style.onGrid((joined ? 0 : _padY) + pieces.implicitHeight + _padY)

  // Found by a search.
  Rectangle {
    anchors.fill: parent
    visible: block.found
    radius: Style.cornerRadius
    color: Style.hoverFill
  }

  Column {
    id: pieces
    x: block._padX
    y: block.joined ? 0 : block._padY
    width: Math.max(0, block.width - 2 * block._padX)
    spacing: Style.space(4)
  }
}
