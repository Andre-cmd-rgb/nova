import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// A week, or a day: the days across, their all-day events and tasks along
// the top, and the hours down with the timed events in them. A drag over the
// empty hours makes an event as long, a double click one of an hour.
Item {
  id: view

  required property var calendar

  readonly property var days: calendar.days
  readonly property var occs: calendar.occs
  // The whole day where there is room for it.
  readonly property int hourHeight: Math.max(Style.space(44), Math.ceil(grid.height / 24))
  // The hours' names, and what is left of the width when every day has as
  // many whole pixels.
  readonly property int gutter: width - columnWidth * days.length
  readonly property int columnWidth: Math.max(0, Math.floor((width - Style.space(width < Style.space(560) ? 52 : 60)) / days.length))

  // The all-day part shows three lines, or all of them once asked.
  property bool expanded: false
  onDaysChanged: expanded = false
  readonly property var dayLists: days.map(function (d) { return Model.dayItems(view.occs, d) })
  readonly property var rows: Model.rowLines(dayLists, expanded ? 1000 : 3)
  readonly property int most: Math.max.apply(null, rows.map(function (r) { return r.lines.length + (r.more ? 1 : 0) }))

  // The days a drag has swept over in the all-day part (Sweep.qml), or null.
  property var swept: null

  function dayAt(x) {
    return days[Math.max(0, Math.min(days.length - 1, Math.floor((x - gutter) / columnWidth)))]
  }

  // Where a drag is over the hours, and where it would land: its column and
  // the minutes it would start at, as the edges of the quarter hours have it.
  readonly property var dragPos: calendar.dragging ? grid.mapFromItem(calendar.content, calendar.dragPoint.x, calendar.dragPoint.y) : Qt.point(-1, -1)
  readonly property int dropColumn: !calendar.dragging || dragPos.y < 0 || dragPos.y > grid.height || dragPos.x < gutter || dragPos.x >= width ? -1
    : Math.floor((dragPos.x - gutter) / columnWidth)
  readonly property int dropMinutes: {
    if (dropColumn < 0) return 0
    var top = (dragPos.y + grid.contentY - calendar.dragGrab.y) * 60 / hourHeight - calendar.dragBefore
    return Math.max(0, Math.min(1440 - 15, Model.snap(top, 15)))
  }
  readonly property int dropLength: {
    var o = calendar.dragOcc
    if (!o || o.item.kind === "task") return 30
    return o.item.allDay ? 60 : Math.max(15, Math.round((o.end - o.start) / Model.MINUTE))
  }

  function minutesAt(y) {
    return Math.max(0, Math.min(1440, y * 60 / hourHeight))
  }

  function scrollTo(y) {
    grid.contentY = Math.max(0, Math.min(24 * hourHeight - grid.height, y))
  }

  // The hours in view stay in view as they grow or shrink with the window.
  property int hadHeight: 0
  onHourHeightChanged: {
    if (hadHeight > 0) scrollTo(grid.contentY * hourHeight / hadHeight)
    hadHeight = hourHeight
  }

  // Seven in the morning at the top, its name whole, or, this week, three
  // hours before now.
  function scrollToMorning() {
    if (!parent) return
    var minutes = days.indexOf(calendar.today) >= 0 ? Math.max(7 * 60, Model.minutesInDay(calendar.now) - 3 * 60) : 7 * 60
    scrollTo(minutes * hourHeight / 60 - Style.space(12))
  }

  // An event reached with Tab, scrolled into view.
  function reveal(box) {
    if (box.y < grid.contentY || box.y + box.height > grid.contentY + grid.height) scrollTo(box.y - hourHeight)
  }

  // Once it is laid out. A timer goes with the view: what Qt.callLater calls may
  // come after it, as the calendar is closed again at once.
  Timer {
    interval: 0
    running: true
    onTriggered: view.scrollToMorning()
  }

  // ---- the days

  Row {
    id: header
    x: view.gutter
    height: Style.space(48)

    Repeater {
      model: view.days

      Item {
        id: dayHead
        required property var modelData
        width: view.columnWidth
        height: header.height

        Column {
          anchors.centerIn: parent
          spacing: Style.space(2)
          Words {
            anchors.horizontalCenter: parent.horizontalCenter
            text: view.calendar.weekdayName(dayHead.modelData)
            quiet: true
            font.pixelSize: Style.font.caption
            font.letterSpacing: Style.font.capsSpacing
            font.bold: true
          }
          DayNumber {
            anchors.horizontalCenter: parent.horizontalCenter
            calendar: view.calendar
            day: dayHead.modelData
            size: Style.font.title
            height: Style.space(24)
          }
        }
      }
    }
  }

  // ---- all day

  Item {
    id: allDay
    anchors.top: header.bottom
    width: parent.width
    height: Math.max(1, view.most) * Style.space(22) + Style.space(6)
    // Over the hours: a drag here is for a day, not for a time.
    z: 2

    Words {
      width: view.gutter - Style.space(6)
      y: Style.space(6)
      horizontalAlignment: Text.AlignRight
      text: "All day"
      quiet: true
      font.pixelSize: Style.font.caption
      visible: !less.visible
    }
    Button {
      id: less
      visible: view.expanded
      anchors.right: parent.left
      anchors.rightMargin: -view.gutter + Style.space(4)
      tabStop: true
      iconText: "󰅃"
      iconSize: Style.font.caption
      tooltipText: "Show less"
      onClicked: view.expanded = false
    }

    Repeater {
      model: view.days

      DropArea {
        id: cell
        required property var modelData
        required property int index
        readonly property var list: view.dayLists[index] || []
        readonly property bool swept: view.swept !== null && modelData >= view.swept[0] && modelData <= view.swept[1]
        x: view.gutter + index * view.columnWidth
        z: 7 - index
        width: view.columnWidth
        height: allDay.height
        keys: ["nova-calendar"]
        onDropped: function (drop) { view.calendar.dropAt("allday", modelData, 0) }

        Rectangle {
          anchors.fill: parent
          color: cell.containsDrag ? Style.hoverFill : cell.swept ? Style.selectedFill : "transparent"
        }
        PanelSeparator { upright: true }

        Sweep {
          anchors.fill: parent
          grid: view
          day: cell.modelData
        }

        Lines {
          y: Style.space(3)
          content: view.rows[cell.index] || { lines: [], more: 0 }
          calendar: view.calendar
          day: cell.modelData
          onMoreAsked: view.expanded = true
        }
      }
    }
  }

  PanelSeparator {
    id: rule
    anchors.top: allDay.bottom
  }

  // ---- the hours

  Flickable {
    id: grid
    anchors.top: rule.bottom
    anchors.bottom: parent.bottom
    width: parent.width
    contentWidth: width
    contentHeight: 24 * view.hourHeight
    boundsBehavior: Flickable.StopAtBounds
    clip: true

    Repeater {
      model: 24

      Item {
        required property int index
        y: index * view.hourHeight
        width: grid.width
        height: view.hourHeight

        Words {
          visible: index > 0
          width: view.gutter - Style.space(6)
          y: -height / 2
          horizontalAlignment: Text.AlignRight
          text: view.calendar.hourLabel(index)
          quiet: true
          font.pixelSize: Style.font.caption
        }
        PanelSeparator {
          x: view.gutter
          width: parent.width - x
        }
      }
    }

    Repeater {
      model: view.days

      Item {
        id: column
        required property var modelData
        required property int index
        readonly property real day: modelData
        // A new event dragged out over the empty hours, in minutes.
        property int pickFrom: -1
        property int pickTo: -1

        x: view.gutter + index * view.columnWidth
        width: view.columnWidth
        height: grid.contentHeight

        PanelSeparator { upright: true }

        MouseArea {
          anchors.fill: parent
          preventStealing: true
          property int start: 0
          property real startY: 0
          onPressed: function (mouse) {
            view.calendar.focusKeys()
            start = Math.floor(view.minutesAt(mouse.y) / 15) * 15
            startY = mouse.y
          }
          onPositionChanged: function (mouse) {
            if (column.pickFrom < 0 && Math.abs(mouse.y - startY) < Style.space(6)) return
            var at = view.minutesAt(mouse.y)
            column.pickFrom = Math.min(start, Math.floor(at / 15) * 15)
            column.pickTo = Math.max(start + 15, Math.ceil(at / 15) * 15)
          }
          onReleased: {
            if (column.pickFrom < 0) return
            view.calendar.newEvent(Model.atMinutes(column.day, column.pickFrom), Model.atMinutes(column.day, column.pickTo), false)
            column.pickFrom = column.pickTo = -1
          }
          onCanceled: column.pickFrom = column.pickTo = -1
          onDoubleClicked: function (mouse) {
            var at = Math.min(1440 - 60, Math.floor(view.minutesAt(mouse.y) / 30) * 30)
            view.calendar.newEvent(Model.atMinutes(column.day, at), Model.atMinutes(column.day, at + 60), false)
          }
        }

        Repeater {
          model: Model.dayLayout(view.occs, column.day)

          EventBox {
            calendar: view.calendar
            day: column.day
            hourHeight: view.hourHeight
            columnWidth: view.columnWidth
          }
        }

        // The new event being dragged out, and where a dragged one would go.
        Ghost {
          visible: column.pickFrom >= 0
          from: column.pickFrom
          to: column.pickTo
          text: view.calendar.clock(Model.atMinutes(column.day, from)) + "–" + view.calendar.clock(Model.atMinutes(column.day, to))
        }
        Ghost {
          visible: view.dropColumn === column.index
          from: view.dropMinutes
          to: Math.min(1440, view.dropMinutes + view.dropLength)
          tint: view.calendar.dragOcc ? view.calendar.colorOf(view.calendar.dragOcc.item) : Commons.Color.accent
          text: view.calendar.clock(Model.atMinutes(column.day, from))
        }

        Rectangle {
          visible: column.day === view.calendar.today
          z: 6
          y: Model.minutesInDay(view.calendar.now) * view.hourHeight / 60 - height / 2
          width: parent.width
          height: Style.space(2)
          color: Commons.Color.urgent
          Rectangle {
            x: -width / 2
            anchors.verticalCenter: parent.verticalCenter
            width: Style.space(8)
            height: width
            radius: width / 2
            color: Commons.Color.urgent
          }
        }
      }
    }
  }

  component Ghost: Rectangle {
    property int from: 0
    property int to: 0
    property color tint: Commons.Color.accent
    property alias text: words.text
    x: Style.space(2)
    z: 7
    width: parent.width - Style.space(4)
    y: from * view.hourHeight / 60
    height: (to - from) * view.hourHeight / 60
    radius: Style.smallRadius
    color: Qt.alpha(tint, 0.24)
    border.width: Style.space(2)
    border.color: tint
    Words {
      id: words
      x: Style.space(8)
      y: Style.space(3)
      width: parent.width - x
      font.pixelSize: Style.font.caption
      font.bold: true
    }
  }

  TouchpadScroll {
    anchors.fill: grid
    flickable: grid
  }

  // The hours a drag can land in are those in view, not the ones scrolled
  // away under the all-day part.
  Repeater {
    model: view.days

    DropArea {
      required property var modelData
      required property int index
      x: view.gutter + index * view.columnWidth
      y: grid.y
      width: view.columnWidth
      height: grid.height
      keys: ["nova-calendar"]
      onDropped: function (drop) { view.calendar.dropAt("time", modelData, view.dropMinutes) }
    }
  }

  // Near the top or the bottom, a drag scrolls the hours.
  Timer {
    interval: 30
    repeat: true
    running: view.dropColumn >= 0 && (view.dragPos.y < Style.space(28) || view.dragPos.y > grid.height - Style.space(28))
    onTriggered: view.scrollTo(grid.contentY + (view.dragPos.y < Style.space(28) ? -1 : 1) * Style.space(10))
  }
}
