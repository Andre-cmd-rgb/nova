import QtQuick
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

// One line of an item: an event over whole days as a filled bar, one line
// over all the days it is on; a timed event with its colour beside it; a task
// with its box to tick.
Mark {
  id: chip

  // At the line's end, quiet, where there is room for it: a start, or an
  // overdue task's day.
  property string note: ""
  // How many days from this one its line goes on in the same row, and
  // whether it came from the day before in it, which has its title.
  property int span: 1
  property bool joined: false

  readonly property real nextDay: Model.addDays(day, 1)
  readonly property bool bar: !isTask && (item.allDay || (occ.start < day) || occ.end > nextDay)
  readonly property bool comes: bar && day > 0 && occ.start < day
  readonly property bool goes: bar && day > 0 && occ.end > nextDay
  readonly property int gap: Style.space(3)

  x: comes ? 0 : gap
  width: (parent ? parent.width : 0) - x - (goes ? 0 : gap)
  height: Style.space(22)
  before: isTask ? box.width + Style.space(6) : 0

  radius: Style.smallRadius
  topLeftRadius: comes ? 0 : radius
  bottomLeftRadius: topLeftRadius
  topRightRadius: goes ? 0 : radius
  bottomRightRadius: topRightRadius
  color: bar ? Qt.tint(Commons.Color.background, Qt.alpha(tint, hot ? 0.36 : 0.24)) : hot ? Style.hoverFill : "transparent"

  Rectangle {
    visible: !chip.isTask && !chip.bar
    x: Style.space(2)
    anchors.verticalCenter: parent.verticalCenter
    width: Style.space(3)
    height: parent.height - Style.space(8)
    radius: width / 2
    color: chip.tint
  }

  // The box to tick, which takes its own click and does not open the task.
  Words {
    id: box
    visible: chip.isTask
    x: Style.space(4)
    width: Style.space(16)
    anchors.verticalCenter: parent.verticalCenter
    text: chip.item.done ? "󰄵" : "󰄱"
    color: chip.item.done ? Commons.Color.mutedText : chip.tint
    font.pixelSize: Style.font.icon
    TapHandler { onTapped: chip.calendar.toggleTask(chip.item) }
  }

  Words {
    id: words
    visible: !chip.joined
    anchors.verticalCenter: parent.verticalCenter
    x: chip.isTask ? box.x + box.width + Style.space(4) : Style.space(8)
    width: Math.max(0, chip.width + (chip.span - 1) * (chip.parent ? chip.parent.width : 0) - x - Style.space(4) -
      (tail.visible ? tail.implicitWidth + Style.space(6) : 0))
    text: chip.title
    quiet: chip.item.done
    font.pixelSize: Style.font.caption
    font.strikeout: chip.item.done
  }
  Words {
    id: tail
    visible: chip.note !== "" && chip.span === 1 && chip.width >= Style.space(130)
    anchors.verticalCenter: parent.verticalCenter
    anchors.right: parent.right
    anchors.rightMargin: Style.space(4)
    text: chip.note
    quiet: true
    font.pixelSize: Style.font.caption
  }
}
