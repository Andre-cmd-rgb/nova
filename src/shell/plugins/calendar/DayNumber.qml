import QtQuick
import qs.Commons
import qs.Commons as Commons
import "../../Commons/ClockFormat.js" as ClockFormat

// A day's number, today's in a pill of the accent. Pressed, it opens that day.
Line {
  id: number

  required property var calendar
  required property real day
  property bool quiet: false
  property real size: Style.font.bodySmall
  property string label: new Date(day).getDate()
  readonly property bool isToday: day === calendar.today

  // Each of a month's would be a stop for Tab: D, W and the arrows do as much.
  tabStop: false
  name: ClockFormat.dayOf(day, "dddd d MMMM")
  width: Math.max(words.implicitWidth + Style.space(12), height)
  height: Style.space(20)
  radius: Style.cornerRadius > 0 ? height / 2 : 0
  restColor: isToday ? Commons.Color.accent : "transparent"
  fillState: under && !isToday ? "hover-cursor" : ""
  onClicked: calendar.showDay(day, "day")

  Words {
    id: words
    anchors.centerIn: parent
    text: number.label
    quiet: number.quiet
    color: number.isToday ? Commons.Color.background : quiet ? Commons.Color.mutedText : Commons.Color.foreground
    font.pixelSize: number.size
    font.bold: number.isToday
  }
}
