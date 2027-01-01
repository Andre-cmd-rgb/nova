import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// The clock card's month (MonthSheet.qml): always six weeks, so that the card
// keeps its height, with the ISO week numbers at the left. The W over them
// switches the day weeks start on. Today is in the accent, as in the
// calendar, and the day chosen tinted; a click chooses a day, and a double click opens Nova's calendar
// there, where it is on.
Row {
  id: grid

  required property var panel

  readonly property color ink: panel.ink
  readonly property int dayWidth: Style.space(52)
  readonly property int dayHeight: Style.space(36)
  readonly property int headHeight: Style.space(16)
  readonly property int lineGap: Style.spacing.xxs
  // Days are named in English, as all of Nova's text is; the day weeks start
  // on is the region's custom, not a word.
  readonly property var english: Qt.locale("en_US")

  spacing: Style.space(2)

  // The W, then the week numbers.
  Column {
    spacing: grid.lineGap

    Rectangle {
      width: Style.space(32)
      height: grid.headHeight
      radius: Style.cornerRadius
      color: startPointer.containsMouse ? Style.hoverFillFor(grid.ink, Commons.Color.accent) : "transparent"

      Heading {
        anchors.fill: parent
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        text: "W"
        color: startPointer.containsMouse ? Style.hoverStateColor(grid.ink, Commons.Color.accent) : Commons.Color.quieter(grid.ink, Commons.Color.popups.background, 0.53)
      }

      MouseArea {
        id: startPointer
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: grid.panel.clock.toggleWeekStart()
      }

      Accessible.role: Accessible.Button
      Accessible.name: startTip.text
      Accessible.onPressAction: grid.panel.clock.toggleWeekStart()

      PanelToolTip {
        id: startTip
        visible: startPointer.containsMouse
        text: "Start weeks on " + grid.english.dayName(Model.otherWeekStart(grid.panel.clock.weekStart), Locale.LongFormat)
        fontFamily: grid.panel.family
      }
    }

    Repeater {
      model: grid.panel.weeks

      Text {
        required property var modelData
        width: Style.space(32)
        height: grid.dayHeight
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        textFormat: Text.PlainText
        text: modelData.week
        color: Commons.Color.quieter(grid.ink, Commons.Color.popups.background, 0.53)
        font.family: grid.panel.family
        font.pixelSize: Style.font.caption
      }
    }
  }

  // The gutter, with a hairline down it beside the weeks, not the names.
  Item {
    width: Style.space(14)
    height: days.height

    Rectangle {
      x: Math.round((parent.width - width) / 2)
      y: grid.headHeight + grid.lineGap
      width: Style.spacing.hairline
      height: parent.height - y
      color: grid.ink
      opacity: 0.1
    }
  }

  Grid {
    id: days
    columns: 7
    columnSpacing: grid.spacing
    rowSpacing: grid.lineGap

    Repeater {
      model: Model.weekdayOrder(grid.panel.clock.weekStart)

      Heading {
        required property int modelData
        width: grid.dayWidth
        height: grid.headHeight
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        text: String(grid.english.dayName(modelData, Locale.ShortFormat)).toUpperCase()
        color: Commons.Color.quieter(grid.ink, Commons.Color.popups.background, 0.67)
      }
    }

    Repeater {
      model: grid.panel.days

      Rectangle {
        id: cell

        required property var modelData
        readonly property string key: modelData.key

        width: grid.dayWidth
        height: grid.dayHeight
        radius: Style.cornerRadius
        color: key === grid.panel.chosen && !modelData.today ? Style.hoverFillFor(grid.ink, Commons.Color.accent) : "transparent"

        // Something on the day.
        Rectangle {
          visible: grid.panel.busy[cell.key] === true
          anchors.horizontalCenter: parent.horizontalCenter
          anchors.bottom: parent.bottom
          anchors.bottomMargin: Style.spacing.xxs
          width: Style.space(4)
          height: width
          radius: width / 2
          color: Style.selectedStateColor(grid.ink, Commons.Color.accent)
        }

        Accessible.role: Accessible.Button
        Accessible.name: grid.english.toString(Model.noonOf(key), "dddd, MMMM d") + (modelData.today ? ", today" : "") + (grid.panel.busy[key] === true ? ", busy" : "")
        Accessible.selected: key === grid.panel.chosen
        Accessible.onPressAction: grid.panel.choose(key)

        TapHandler {
          onTapped: grid.panel.choose(cell.key)
          onDoubleTapped: grid.panel.openCalendar(cell.key)
        }

        Rectangle {
          anchors.centerIn: parent
          width: Math.max(number.implicitWidth + Style.space(12), height)
          height: Style.space(20)
          radius: Style.cornerRadius > 0 ? height / 2 : 0
          color: cell.modelData.today ? Commons.Color.accent : "transparent"

          Text {
            id: number
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: cell.modelData.day
            color: cell.modelData.today ? Commons.Color.popups.background
              : !cell.modelData.inMonth ? Commons.Color.quieter(grid.ink, Commons.Color.popups.background, 0.45)
              : cell.modelData.weekend ? Commons.Color.quieter(grid.ink, Commons.Color.popups.background, 0.69) : grid.ink
            font.family: grid.panel.family
            font.pixelSize: Style.font.body
            font.bold: cell.modelData.today
          }
        }
      }
    }
  }

  // A column's name, in bold small capitals.
  component Heading: Text {
    textFormat: Text.PlainText
    font.family: grid.panel.family
    font.pixelSize: Style.font.caption
    font.letterSpacing: Style.font.capsSpacing
    font.bold: true
  }
}
