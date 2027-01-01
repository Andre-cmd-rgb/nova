import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../../Commons/ClockFormat.js" as ClockFormat

// Set hours, every day: from one time of day to another, each picked on the
// half hour and shown as the bar clock has its hours. A pick sends its own end
// alone, "from" or "to", as a command takes it ("22:00"). A time set by hand
// is offered too.
ListRow {
  id: hours

  property string from: "22:00"
  property string to: "07:00"
  property bool twentyFour: true
  signal picked(string end, string time)

  function times(current) {
    const list = []
    for (let minutes = 0; minutes < 24 * 60; minutes += 30) list.push(ClockFormat.written(minutes))
    if (list.indexOf(current) < 0) list.push(current)
    return list.sort().map(time => ({ value: time, label: ClockFormat.shownTime(time, hours.twentyFour) }))
  }

  label: "Hours"

  Row {
    spacing: Style.space(8)
    Dropdown {
      anchors.verticalCenter: parent.verticalCenter
      width: Style.space(96)
      options: hours.times(hours.from)
      value: hours.from
      onChanged: value => { if (value !== hours.from) hours.picked("from", value) }
    }
    Text {
      anchors.verticalCenter: parent.verticalCenter
      text: "to"
      color: Commons.Color.foreground
      font.family: Style.font.family
      font.pixelSize: Style.font.body
    }
    Dropdown {
      anchors.verticalCenter: parent.verticalCenter
      width: Style.space(96)
      options: hours.times(hours.to)
      value: hours.to
      onChanged: value => { if (value !== hours.to) hours.picked("to", value) }
    }
  }
}
