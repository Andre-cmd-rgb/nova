import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// What the clock's card shows: today's date, the share of the year gone, and
// a month with its ISO weeks (MonthGrid.qml). With Nova's calendar on, a day
// with something on it has a dot, and under the month is what the day chosen
// holds (DayAgenda.qml).
//
// The arrows move the day chosen, and the month follows; [ and ] turn a
// month, { and } a year, as the chevrons and the wheel do; t comes back to
// today; Return and c open the calendar on the day; w switches the day weeks
// start on.
PanelKeys {
  id: sheet

  // The bar widget holding the card: its bar, settings and opening.
  required property var clock

  readonly property color ink: Commons.Color.popups.text
  readonly property color soft: Commons.Color.quieter(ink, Commons.Color.popups.background, 0.71)
  readonly property string family: clock.bar ? clock.bar.fontFamily : Style.font.family

  // The month, clear of the card's edge.
  implicitWidth: grid.width + 2 * (Style.spacing.popupPadding + Style.space(8))
  implicitHeight: column.implicitHeight

  // ---- the day, and the month on show

  property date day: new Date()
  readonly property string dayKey: Model.keyOf(day)
  readonly property int year: day.getFullYear()
  readonly property int todayMonth: Model.monthCount(year, day.getMonth())
  property string chosen: dayKey

  // As one number (Model.monthCount), so a turn is a sum.
  property int shown: todayMonth
  readonly property var shownAt: Model.monthAt(shown)
  readonly property bool onToday: shown === todayMonth && chosen === dayKey
  readonly property var weeks: Model.monthGrid(shownAt.year, shownAt.month, clock.weekStart, dayKey)
  readonly property var days: weeks.reduce((all, week) => all.concat(week.days), [])

  // Past midnight the outline goes to the new day, and the day chosen because
  // it was today with it.
  readonly property string clockDay: Model.keyOf(clock.now)
  onClockDayChanged: {
    if (clockDay === dayKey) return
    const following = onToday
    day = clock.now
    if (following) backToToday()
  }

  function turn(months) {
    shown += months
  }

  function choose(key) {
    chosen = key
    shown = Model.monthOf(key)
  }

  function backToToday() {
    choose(dayKey)
  }

  // On opening.
  function refresh() {
    day = new Date()
    backToToday()
    byKeys = false
    scroller.contentY = 0
  }

  // The keys move the day: on a screen too small for the card, its week
  // comes into view, with what is on the day as far as there is room.
  property bool byKeys: false

  function follow() {
    byKeys = true
    const week = Math.floor(days.findIndex(day => day.key === chosen) / 7)
    const top = month.y + grid.headHeight + week * (grid.dayHeight + grid.lineGap)
    scroller.contentY = Math.max(0, Math.min(top, scroller.contentHeight - scroller.height))
  }

  // ---- Nova's calendar, when it is on

  // The calendar's service, as the shell switches it on and off (serviceFor
  // is followed by a binding).
  readonly property var calendar: clock.bar && clock.bar.shell && typeof clock.bar.shell.serviceFor === "function"
    ? clock.bar.shell.serviceFor("nova.calendar") : null
  // Read through `items`, so that they follow the calendar's changes.
  readonly property var busy: calendar && calendar.items ? calendar.busyDays(dayStart(days[0].key), dayStart(days[days.length - 1].key, 1)) : ({})
  readonly property var agenda: calendar && calendar.items ? calendar.agenda(dayStart(chosen)) : []

  // The first moment of the day <key>, or of the day <after> days on, as
  // the calendar counts days; NaN with no calendar.
  function dayStart(key, after) {
    return calendar ? calendar.dayStart(key, after) : NaN
  }

  function openCalendar(key) {
    if (!calendar) return
    clock.close()
    calendar.show(Model.noonOf(key).getTime())
  }

  // ---- keys

  readonly property var turns: ({ "[": -1, "]": 1, "{": -12, "}": 12 })

  function byLetter(key) {
    if (turns[key]) turn(turns[key])
    else if (key === "t") backToToday()
    else if (key === "c") openCalendar(chosen)
    else if (key === "w") clock.toggleWeekStart()
  }

  panel: clock
  onStepped: (dx, dy) => {
    sheet.choose(Model.dayAfter(sheet.chosen, dx + 7 * dy))
    sheet.follow()
  }
  onActivated: sheet.openCalendar(sheet.chosen)
  onStruck: text => sheet.byLetter(text.toLowerCase())

  Flickable {
    id: scroller
    anchors.fill: parent
    contentWidth: column.width
    contentHeight: column.implicitHeight
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    // Only a screen too small for all of it scrolls.
    interactive: column.implicitHeight > height || grid.width > width
    onContentHeightChanged: if (sheet.byKeys) sheet.follow()

    Column {
      id: column
      width: Math.max(scroller.width, grid.width)
      spacing: Style.space(8)

      // Today's date; from another day, a click comes back.
      Text {
        id: hero
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.min(implicitWidth, grid.width)
        elide: Text.ElideRight
        textFormat: Text.PlainText
        text: Qt.locale("en_US").toString(sheet.day, "MMMM d")
        color: heroPointer.containsMouse ? Style.hoverStateColor(sheet.ink, Commons.Color.accent) : sheet.ink
        font { family: sheet.family; pixelSize: Style.font.hero; bold: true }

        MouseArea {
          id: heroPointer
          anchors.fill: parent
          enabled: !sheet.onToday
          hoverEnabled: enabled
          cursorShape: Qt.PointingHandCursor
          onClicked: sheet.backToToday()

          PanelToolTip {
            visible: heroPointer.containsMouse
            text: "Back to today"
            fontFamily: sheet.family
          }
        }
      }

      // The year, filled as far as it has gone.
      Item {
        id: yearRail
        readonly property real share: Model.yearShare(sheet.year, sheet.day.getMonth(), sheet.day.getDate())

        anchors.horizontalCenter: parent.horizontalCenter
        width: grid.width
        height: yearName.implicitHeight + Style.space(8)

        Small {
          id: yearName
          anchors { left: parent.left; verticalCenter: parent.verticalCenter }
          text: sheet.year
        }

        Small {
          id: yearGone
          anchors { right: parent.right; verticalCenter: parent.verticalCenter }
          text: Model.percent(yearRail.share) + "%"
        }

        Rectangle {
          anchors { left: yearName.right; right: yearGone.left; margins: Style.space(12); verticalCenter: parent.verticalCenter }
          height: Style.space(4)
          radius: Style.cornerRadius > 0 ? height / 2 : 0
          color: Qt.alpha(sheet.ink, 0.12)

          Rectangle {
            width: Math.round(parent.width * yearRail.share)
            height: parent.height
            radius: parent.radius
            color: Style.selectedStateColor(sheet.ink, Commons.Color.accent)
          }
        }
      }

      // The month's name between its chevrons, which stand at the month's
      // edges.
      Item {
        anchors.horizontalCenter: parent.horizontalCenter
        width: grid.width
        height: Math.max(monthName.implicitHeight, back.implicitHeight)

        // At noon: a 1st of the month with no midnight (Havana, April 2012)
        // is still named for its month.
        Text {
          id: monthName
          anchors.centerIn: parent
          textFormat: Text.PlainText
          text: Qt.locale("en_US").toString(new Date(sheet.shownAt.year, sheet.shownAt.month, 1, 12), "MMMM yyyy").toUpperCase()
          color: sheet.ink
          font { family: sheet.family; pixelSize: Style.font.body; letterSpacing: Style.font.capsSpacing; bold: true }
        }

        Chevron {
          id: back
          anchors.left: parent.left
          months: -1
        }

        Chevron {
          anchors.right: parent.right
          months: 1
        }
      }

      // The wheel turns the month anywhere across the card.
      Item {
        id: month
        width: parent.width
        height: grid.height

        // In whole notches: a touchpad's turns are many and small.
        WheelHandler {
          property real left: 0
          acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
          onWheel: event => {
            const turned = Util.wheelSteps(left, event.angleDelta.y)
            left = turned.remainder
            if (turned.steps !== 0) sheet.turn(-turned.steps)
          }
        }

        MonthGrid {
          id: grid
          anchors.horizontalCenter: parent.horizontalCenter
          panel: sheet
        }
      }

      DayAgenda {
        visible: sheet.calendar !== null
        anchors.horizontalCenter: parent.horizontalCenter
        width: grid.width
        panel: sheet
      }
    }
  }

  component Small: Text {
    textFormat: Text.PlainText
    color: sheet.soft
    font { family: sheet.family; pixelSize: Style.font.bodySmall }
  }

  // A month back (-1) or on (1). Its glyph, not its button, lines up with the
  // month's edge.
  component Chevron: PanelActionButton {
    property int months

    anchors.verticalCenter: parent.verticalCenter
    anchors.margins: -Style.space(9)
    iconText: months < 0 ? "󰅁" : "󰅂"
    tooltipText: months < 0 ? "Previous month" : "Next month"
    foreground: sheet.ink
    fontFamily: sheet.family
    onClicked: sheet.turn(months)

    Accessible.role: Accessible.Button
    Accessible.name: tooltipText
    Accessible.onPressAction: sheet.turn(months)
  }
}
