import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// What the search finds, over the calendar: each item at its next time, or
// its last, the coming ones first. Pressed, one goes to its day and opens.
Rectangle {
  id: results

  required property var calendar
  property string query: ""
  readonly property var found: calendar.store && query.trim() !== "" ? Model.search(calendar.store.items, query, calendar.now) : []

  color: Commons.Color.background

  // The clicks and the wheel are the results', not the calendar's under them.
  MouseArea {
    anchors.fill: parent
    onWheel: function (wheel) { wheel.accepted = true }
  }

  Label {
    visible: results.found.length === 0
    anchors.horizontalCenter: parent.horizontalCenter
    y: Style.space(40)
    text: "No results"
    quiet: true
  }

  ListView {
    id: view
    anchors.fill: parent
    anchors.margins: Style.space(8)
    model: results.found
    clip: true
    boundsBehavior: Flickable.StopAtBounds

    delegate: Line {
      id: row
      required property var modelData
      readonly property var item: modelData.item
      readonly property bool past: modelData.start > 0 && Math.max(modelData.end, modelData.start + 1) <= results.calendar.now
      width: view.width
      height: Style.space(44)
      name: title.text + ", " + detail.text
      onClicked: results.calendar.showResult(modelData)
      onActiveFocusChanged: if (activeFocus) view.positionViewAtIndex(results.found.indexOf(modelData), ListView.Contain)

      Rectangle {
        x: Style.space(8)
        anchors.verticalCenter: parent.verticalCenter
        width: Style.space(4)
        height: parent.height - Style.space(16)
        radius: width / 2
        color: results.calendar.colorOf(row.item)
      }
      Column {
        x: Style.space(20)
        width: parent.width - x - Style.space(8)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.space(2)
        Label {
          id: title
          width: parent.width
          text: row.item.title || (row.item.kind === "task" ? "Task" : "Event")
          quiet: row.past
          font.strikeout: row.item.done
        }
        Label {
          id: detail
          width: parent.width
          text: results.calendar.when(row.modelData) + (row.item.location ? " · " + row.item.location : "")
          quiet: true
          font.pixelSize: Style.font.bodySmall
        }
      }
    }
  }

  TouchpadScroll {
    anchors.fill: view
    flickable: view
  }
}
