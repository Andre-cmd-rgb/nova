import QtQuick
import qs.Commons
import qs.Ui
import "Model.js" as Model
import "../../Commons/ClockFormat.js" as ClockFormat

// The tasks the calendar has no day for, and those left undone from days
// gone by. One is dragged from here onto a day or a time; a task dragged here
// has its day taken away.
DropArea {
  id: list

  required property var calendar

  readonly property var items: calendar.store ? calendar.store.items : []
  readonly property var overdue: Model.overdueTasks(items, calendar.today)
  readonly property var undated: Model.undatedTasks(items)

  keys: ["nova-calendar"]
  onDropped: function (drop) { calendar.dropAt("undated", 0, 0) }

  function occOf(task) {
    var due = task.due === null ? 0 : task.due
    return { item: task, uid: task.uid, start: due, end: due, instance: due, recurring: false }
  }

  Rectangle {
    anchors.fill: parent
    color: list.containsDrag && list.calendar.dragOcc && list.calendar.dragOcc.item.kind === "task" ? Style.hoverFill : "transparent"
  }

  Words {
    id: heading
    x: Style.space(12)
    y: Style.space(12)
    text: "Tasks"
    font.pixelSize: Style.font.heading
    font.bold: true
  }

  TextField {
    id: field
    anchors.top: heading.bottom
    anchors.topMargin: Style.space(8)
    x: Style.space(12)
    width: parent.width - 2 * x
    placeholderText: "Add a task"
    Accessible.name: placeholderText
    onAccepted: {
      var title = text.trim()
      if (title) list.calendar.store.addTask({ title: title, due: null, calendar: list.calendar.calendarFor("task") })
      text = ""
    }
    Keys.onEscapePressed: {
      text = ""
      list.calendar.focusKeys()
    }
  }

  Flickable {
    id: scroll
    anchors.top: field.bottom
    anchors.topMargin: Style.space(8)
    anchors.bottom: parent.bottom
    x: Style.space(8)
    width: parent.width - 2 * x
    contentHeight: rows.implicitHeight + Style.space(12)
    boundsBehavior: Flickable.StopAtBounds
    clip: true

    Column {
      id: rows
      width: parent.width

      Repeater {
        model: [{ heading: "OVERDUE", tasks: list.overdue }, { heading: "NO DAY", tasks: list.undated }]

        Column {
          id: group
          required property var modelData
          visible: modelData.tasks.length > 0
          width: rows.width
          bottomPadding: Style.space(8)

          PanelSectionHeader {
            x: Style.space(6)
            height: Style.space(24)
            verticalAlignment: Text.AlignVCenter
            text: group.modelData.heading
          }
          Repeater {
            model: group.modelData.tasks

            Chip {
              required property var modelData
              occ: list.occOf(modelData)
              calendar: list.calendar
              day: modelData.due === null ? 0 : Model.dayStart(modelData.due)
              note: modelData.due === null ? "" : ClockFormat.dayOf(modelData.due, "d MMM")
              height: Style.space(24)
            }
          }
        }
      }
    }
  }

  TouchpadScroll {
    anchors.fill: scroll
    flickable: scroll
  }
}
