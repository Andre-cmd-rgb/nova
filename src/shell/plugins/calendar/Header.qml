import QtQuick
import qs.Commons
import qs.Ui

// The window's top: the days it shows, the way to others, the search and a
// new event; on two lines where the window is too narrow for one.
Item {
  id: header

  required property var calendar

  readonly property bool narrow: width < Style.space(880)
  readonly property bool tiny: width < Style.space(360)
  // Where there is no room for the search beside the days, it takes theirs.
  property bool searching: false
  readonly property bool titled: !narrow || !(searching || calendar.query !== "")
  readonly property int pad: Style.space(tiny ? 8 : 12)
  readonly property int gap: Style.space(8)
  readonly property int line: Style.space(narrow ? 44 : 56)

  function search() {
    searching = true
    field.forceActiveFocus()
  }

  height: narrow ? 2 * line : line

  component Act: Button {
    tabStop: true
    height: Style.space(32)
  }

  Act {
    id: side
    x: header.pad
    y: (header.line - height) / 2
    iconText: "󰃱"
    lit: header.calendar.sidebar
    tooltipText: "Calendars"
    Accessible.name: tooltipText
    onClicked: header.calendar.toggleSidebar()
  }

  Row {
    id: ways
    x: header.narrow ? header.pad : side.x + side.width + header.gap
    y: (header.narrow ? header.line : 0) + (header.line - height) / 2
    spacing: Style.space(4)
    Act {
      text: header.tiny ? "" : "Today"
      iconText: header.tiny ? "󰃶" : ""
      bordered: true
      tooltipText: "T"
      onClicked: header.calendar.showToday()
    }
    Act {
      iconText: "󰅁"
      tooltipText: "Previous " + header.calendar.page
      Accessible.name: tooltipText
      onClicked: header.calendar.step(-1)
    }
    Act {
      iconText: "󰅂"
      tooltipText: "Next " + header.calendar.page
      Accessible.name: tooltipText
      onClicked: header.calendar.step(1)
    }
  }

  Label {
    id: days
    visible: header.titled
    x: (header.narrow ? side.x + side.width : ways.x + ways.width) + header.gap
    width: (header.narrow ? right.x : field.x) - header.gap - x
    height: header.line
    verticalAlignment: Text.AlignVCenter
    text: whole.advanceWidth <= width ? header.calendar.title : header.calendar.shortTitle
    font.pixelSize: Style.font.heading
    font.bold: true
    Accessible.role: Accessible.Heading
    Accessible.name: header.calendar.title
    TextMetrics { id: whole; font: days.font; text: header.calendar.title }
  }

  TextField {
    id: field
    visible: !header.narrow || !header.titled
    x: header.narrow ? days.x : right.x - header.gap - width
    y: (header.line - height) / 2
    width: header.narrow ? right.x - header.gap - x : Style.space(200)
    height: Style.space(32)
    placeholderText: "Search"
    text: header.calendar.query
    Accessible.name: "Search"
    onTextEdited: header.calendar.query = text
    onActiveFocusChanged: if (!activeFocus) header.searching = false
    onAccepted: header.calendar.showFirst()
    Keys.onEscapePressed: {
      header.calendar.query = ""
      header.calendar.focusKeys()
    }
  }

  Row {
    id: right
    x: header.width - width - header.pad
    y: (header.line - height) / 2
    spacing: header.gap
    Act {
      visible: header.narrow && header.titled
      iconText: "󰍉"
      tooltipText: "Search"
      Accessible.name: tooltipText
      onClicked: header.search()
    }
    Item {
      visible: !header.narrow
      width: pages.width
      height: Style.space(32)
    }
    Act {
      iconText: "󰐕"
      text: header.narrow ? "" : "New"
      bordered: true
      tooltipText: header.narrow ? "New" : "N"
      Accessible.name: "New"
      onClicked: header.calendar.newEventNow()
    }
    Act {
      iconText: "󰝖"
      lit: header.calendar.tasksShown
      tooltipText: "Tasks"
      Accessible.name: tooltipText
      onClicked: header.calendar.toggleTasks()
    }
  }

  ButtonGroup {
    id: pages
    x: header.narrow ? header.width - width - header.pad : right.x
    y: (header.narrow ? header.line : 0) + (header.line - height) / 2
    options: header.tiny ? [{ value: "day", label: "D" }, { value: "week", label: "W" }, { value: "month", label: "M" }]
      : [{ value: "day", label: "Day" }, { value: "week", label: "Week" }, { value: "month", label: "Month" }]
    value: header.calendar.page
    onChanged: function (value) { header.calendar.page = value }
  }
}
