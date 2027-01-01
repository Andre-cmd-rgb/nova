import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model
import "../../Commons/ClockFormat.js" as ClockFormat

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

  // Where a column or a row starts, on a whole pixel.
  function columnStart(column) {
    return Math.round(column * cellWidth)
  }
  function rowStart(row) {
    return header.height + Math.round(row * cellHeight)
  }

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
        required property int index
        width: view.columnStart(index + 1) - view.columnStart(index)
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
      readonly property int row: Math.floor(index / 7)
      readonly property bool inMonth: new Date(day).getMonth() === view.calendar.month
      readonly property bool swept: view.swept !== null && day >= view.swept[0] && day <= view.swept[1]
      readonly property var content: view.rows[row][column]
      readonly property int shown: content.lines.length

      x: view.columnStart(column)
      y: view.rowStart(row)
      // The title of an event over several days goes on over the next.
      z: 7 - column
      width: view.columnStart(column + 1) - x
      height: view.rowStart(row + 1) - y
      keys: ["nova-calendar"]
      onDropped: function (drop) { view.calendar.dropAt("day", day, 0) }

      Rectangle {
        anchors.fill: parent
        color: cell.containsDrag ? Style.hoverFill : cell.swept ? Style.selectedFill
          : cell.inMonth ? "transparent" : Qt.alpha(Commons.Color.foreground, 0.03)
      }
      PanelSeparator {}
      PanelSeparator { upright: true; visible: cell.column > 0 }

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
        label: new Date(cell.day).getDate() === 1 ? ClockFormat.dayOf(cell.day, "d MMM") : new Date(cell.day).getDate()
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
