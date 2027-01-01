import QtQuick
import qs.Commons

// What a day shows of Model.rowLines: a chip a line, an empty one where an
// event of the days beside it passes, and how many more there are.
Column {
  id: lines

  required property var content
  required property var calendar
  required property real day
  // Whether a timed event says when it starts.
  property bool noted: false

  signal moreAsked()

  width: parent ? parent.width : 0

  Repeater {
    model: lines.content.lines

    Item {
      id: line
      required property var modelData
      width: lines.width
      height: Style.space(22)

      Loader {
        anchors.fill: parent
        active: line.modelData !== null
        sourceComponent: Item {
          Chip {
            occ: line.modelData.occ
            span: line.modelData.span
            joined: line.modelData.joined
            calendar: lines.calendar
            day: lines.day
            height: Style.space(20)
            note: lines.noted && !isTask && !item.allDay && occ.start >= day ? lines.calendar.clock(occ.start) : ""
          }
        }
      }
    }
  }

  Line {
    visible: lines.content.more > 0
    x: Style.space(3)
    width: parent.width - 2 * x
    height: Style.space(20)
    name: more.text
    onClicked: lines.moreAsked()

    Label {
      id: more
      x: Style.space(5)
      width: parent.width - x
      anchors.verticalCenter: parent.verticalCenter
      text: "+" + lines.content.more + " more"
      quiet: true
      font.pixelSize: Style.font.caption
    }
  }
}
