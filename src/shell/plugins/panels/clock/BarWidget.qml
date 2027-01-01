import QtQuick
import Quickshell
import qs.Commons
import qs.Ui
import "Model.js" as Model
import "../../../Commons/ClockFormat.js" as ClockFormat

// The clock in the bar: the date and time in the format kept in shell.json,
// and under it a card with the month (MonthSheet.qml). A click opens it, a
// right click goes on to the next format, and a middle click asks for a time
// zone.
Panel {
  id: clock
  widgetId: "nova.clock"

  // The clock's minute, which the panel follows past midnight, and the one
  // on the label, which refresh() also sets. Both move with the clock, and
  // at a wake (moveTo).
  property date now: tick.date
  property date stamp: tick.date

  function moveTo(date) {
    now = date
    stamp = date
  }

  // The settings holding the format and its alternate, and the hours they
  // are on: the format's, or `hours` for one with none (ClockFormat.js).
  readonly property string pattern: setting("format", "") || ClockFormat.DEFAULT
  readonly property bool twentyFour: ClockFormat.twentyFourHour(pattern, setting("hours", 24))
  readonly property string alternate: ClockFormat.withTwentyFourHour(setting("formatAlt", "d MMMM 'W'ww yyyy"), twentyFour)
  readonly property var ring: Model.formatRing(pattern, alternate, Model.presetsOn(twentyFour))
  readonly property string label: Model.label(pattern, stamp)

  // The day weeks start on: the setting's, else the locale's.
  readonly property int weekStart: Model.weekStart(setting("weekStartDay", null), Qt.locale().firstDayOfWeek)

  // The mark under the open panel: as wide as the label.
  readonly property real markLength: button.textWidth
  // Its card covers the bar's centre, which keeps the peek shut.
  readonly property bool hidesPeek: true

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // <changes> written into this widget's entry in shell.json. They count at
  // once, on the label and in the panel; the bar's write comes back the
  // same. With no entry (the widget is not in the layout) they last the
  // session.
  function save(changes) {
    const entry = Object.assign({ id: widgetId }, settings, changes)
    entry.id = widgetId
    settings = entry
    bar?.shell?.updateEntryInline(widgetId, entry)
  }

  // ---- what the bar's IPC asks, beside open, close and the toggle

  function refresh() {
    stamp = new Date()
    sheet.refresh()
  }

  // The format after this one, kept, so the label shown is the one kept;
  // and the hours with it, which a format with none cannot keep.
  function cycleFormat() {
    const next = Model.nextFormat(ring, pattern)
    if (next !== "" && next !== pattern) save({ format: next, hours: ClockFormat.keptHours(twentyFour) })
  }

  // Monday and Sunday, either way; from any other day, Monday.
  function toggleWeekStart() {
    save({ weekStartDay: Model.weekStartName(Model.otherWeekStart(weekStart)) })
  }

  function togglePanel() {
    toggle()
  }

  // ---- the panel

  // It opens on today.
  function open() {
    sheet.refresh()
    opened = true
  }

  SystemClock {
    id: tick
    precision: ClockFormat.showsSeconds(clock.pattern) ? SystemClock.Seconds : SystemClock.Minutes
    onDateChanged: clock.moveTo(date)
  }

  // SystemClock's own timer stands still while the machine sleeps, and may
  // come up to a minute late after it: the minute is put right at a wake, a
  // clock set or a new time zone (Wake), and again at the next minute.
  Connections {
    target: Wake
    function onWoke() {
      const now = Date.now()
      clock.moveTo(new Date(now))
      nextMinute.at = now - now % 60000 + 60000
      nextMinute.aim()
    }
  }

  // A Timer may come a little early (a coarse one, by up to 5 %): one that
  // comes before the minute it waits for is aimed again.
  Timer {
    id: nextMinute
    property real at: 0
    function aim() {
      interval = Math.max(1, at - Date.now() + 50)
      restart()
    }
    onTriggered: {
      if (Date.now() < at) aim()
      else clock.moveTo(new Date())
    }
  }

  BarButton {
    id: button
    anchors.fill: parent
    bar: clock.bar
    text: clock.label
    margin: 8.75

    onClicked: function (which) {
      if (which === Qt.RightButton) clock.cycleFormat()
      else if (which === Qt.MiddleButton) clock.bar?.run("nova-menu-timezone")
      else clock.toggle()
    }
  }

  // Over the bar's centre, whichever widget it opens from.
  PanelSurface {
    id: popup
    widget: button
    host: clock
    centred: true
    keys: sheet
    // style-values: the month's own width, its days as wide as fingers
    wantWidth: sheet.implicitWidth
    wantHeight: sheet.implicitHeight

    MonthSheet {
      id: sheet
      anchors.fill: parent
      clock: clock
    }
  }
}
