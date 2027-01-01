import QtQuick
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

// A month: six weeks of days, each with as much of what it has as fits. An
// item is dragged to another day, keeping its time; a drag over empty days
// makes an event on them.
Item {
  id: view

  required property var calendar

  readonly property var weeks: calendar.monthDays
  readonly property real cellWidth: width / 7
  readonly property real cellHeight: (height - header.height) / 6
  readonly property int chipHeight: Style.space(22)
  readonly property int dayLabelHeight: Style.space(24)
  readonly property int fits: Math.max(1, Math.floor((cellHeight - dayLabelHeight - Style.space(2)) / chipHeight))
  readonly property var rows: weeks.map(function (week) {
    return Model.rowLines(week.map(function (day) { return Model.agenda(view.calendar.occs, day) }), view.fits)
  })

  // The first and the last day a drag has swept over (Sweep.qml), or null.
  property var swept: null

  function dayAt(x, y) {
    var week = Math.max(0, Math.min(5, Math.floor((y - header.height) / cellHeight)))
    return weeks[week][Math.max(0, Math.min(6, Math.floor(x / cellWidth)))]
  }

  Row {
    id: header
    height: Style.space(28)

    Repeater {
      model: view.weeks[0]

      Words {
        required property var modelData
        width: view.cellWidth
        height: header.height
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        text: view.calendar.weekdayName(modelData)
        quiet: true
        font.pixelSize: Style.font.caption
        font.letterSpacing: Style.font.capsSpacing
        font.bold: true
      }
    }
  }

  Repeater {
    model: [].concat.apply([], view.weeks)

    DropArea {
      id: cell
      required property var modelData
      required property int index
      readonly property real day: modelData
      readonly property int column: index % 7
      readonly property bool inMonth: new Date(day).getMonth() === view.calendar.month
      readonly property bool swept: view.swept !== null && day >= view.swept[0] && day <= view.swept[1]
      readonly property var content: view.rows[Math.floor(index / 7)][column]
      readonly property int shown: content.lines.length

      x: column * view.cellWidth
      y: header.height + Math.floor(index / 7) * view.cellHeight
      // The title of an event over several days goes on over the next.
      z: 7 - column
      width: view.cellWidth
      height: view.cellHeight
      keys: ["nova-calendar"]
      onDropped: function (drop) { view.calendar.dropAt("day", day, 0) }

      Rectangle {
        anchors.fill: parent
        color: cell.containsDrag ? Style.hoverFill : cell.swept ? Style.selectedFill
          : cell.inMonth ? "transparent" : Qt.alpha(Commons.Color.foreground, 0.03)
      }
      Rule { width: parent.width }
      Rule { height: parent.height; visible: cell.column > 0 }

      Sweep {
        anchors.fill: parent
        grid: view
        day: cell.day
      }

      DayNumber {
        x: Style.space(3)
        y: Style.space(3)
        calendar: view.calendar
        day: cell.day
        label: new Date(cell.day).getDate() === 1 ? Qt.formatDate(new Date(cell.day), "d MMM") : new Date(cell.day).getDate()
        quiet: !cell.inMonth
      }

      Lines {
        y: view.dayLabelHeight
        content: cell.content
        calendar: view.calendar
        day: cell.day
        noted: true
        onMoreAsked: view.calendar.showDay(cell.day, "day")
      }
    }
  }
}
