import QtQuick
import qs.Commons

// A line of a sheet: its name, and what it is for beside it, or under it
// where the sheet is narrow.
Item {
  id: field

  property string label: ""
  default property alias content: flow.data
  readonly property bool stacked: width < Style.space(300)
  readonly property real start: stacked ? 0 : Style.space(88)
  // The room there is for what it is for.
  readonly property real room: width - start

  width: parent ? parent.width : 0
  height: (stacked ? words.height : 0) + flow.implicitHeight

  Words {
    id: words
    width: field.stacked ? field.width : field.start - Style.space(8)
    height: field.stacked ? Style.space(20) : Math.min(flow.implicitHeight, Style.spacing.controlHeight)
    verticalAlignment: Text.AlignVCenter
    text: field.label
    quiet: true
    font.pixelSize: Style.font.bodySmall
  }
  Flow {
    id: flow
    x: field.start
    y: field.stacked ? words.height : 0
    width: field.room
    spacing: Style.space(8)
  }
}
