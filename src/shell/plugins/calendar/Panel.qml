import QtQuick
import Quickshell
import Quickshell.Hyprland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model
import "../../Commons/ClockFormat.js" as ClockFormat

// Calendar: a day, a week or a month of the events and tasks of every
// calendar shown (Service.qml, Calendars.qml), with the calendars at the left
// and the tasks at the right. Everything moves by dragging: an event to
// another time or day, a task to a day, a time, or off its day into the list;
// a drag over empty time makes an event. What a read-only calendar has opens,
// but does not move.
//
// Summoned by the shell, from the menu, the bar's clock, a reminder or the
// CLI; `date` is the day to show, `page` "day", "week" or "month":
//   nova-shell shell summon nova.calendar '{"date":"2026-10-29","page":"month"}'
Item {
  id: root

  // Injected by nova-shell.
  property var shell: null
  property var manifest: null
  property var service: null

  readonly property string pluginId: "nova.calendar"

  property bool closingFromHost: false
  readonly property var pages: [{ id: "week" }, { id: "day" }, { id: "month" }]
  property string page: "week"
  property string query: ""
  // A day in the week or the month on screen.
  property real anchor: Model.dayStart(Date.now())

  readonly property real now: minutes.date.getTime()
  readonly property real today: Model.dayStart(now)

  // The service's calendar; on its own (in qml-smoke), one of its own.
  property bool standalone: false
  readonly property var store: service ? service.store : (ownStore.item || null)

  // ---- the panes at the sides: beside the calendar while that leaves it
  //      room, else one at a time over it (<drawer>)

  readonly property real room: keys.width > 0 ? keys.width : window.implicitWidth
  readonly property int sideWidth: Style.space(208)
  readonly property int tasksWidth: Style.space(248)
  readonly property int least: Style.space(620)
  // As its button left it; before, there when there is more than one calendar.
  property var sidebarWanted: null
  property bool tasksWanted: true
  property string drawer: ""
  readonly property bool sidebarDue: sidebarWanted !== null ? sidebarWanted : store !== null && (store.list.length > 1 || store.unreadable)
  readonly property bool sidebarFits: room >= sideWidth + least
  readonly property bool sidebar: sidebarFits ? sidebarDue : drawer === "calendars"
  readonly property bool tasksFit: room - (sidebarFits && sidebarDue ? sideWidth : 0) >= tasksWidth + least
  readonly property bool tasksShown: tasksFit ? tasksWanted : drawer === "tasks"

  onSidebarFitsChanged: drawer = ""
  onTasksFitChanged: drawer = ""

  function toggleSidebar() {
    if (sidebarFits) sidebarWanted = !sidebar
    else drawer = sidebar ? "" : "calendars"
  }

  function toggleTasks() {
    if (tasksFit) tasksWanted = !tasksShown
    else drawer = tasksShown ? "" : "tasks"
  }

  // ---- the days on screen

  readonly property var labelLocale: Qt.locale("en_US")
  // The bar clock's hours, 24 or 12, which every time of day follows.
  readonly property bool twelveHour: !ClockFormat.twentyFourIn(shell ? shell.shellConfig : null)
  // Where the bar's clock starts its weeks, or else where the locale does.
  readonly property int weekStart: Model.weekStartFrom(clockSetting("weekStartDay"), Qt.locale().firstDayOfWeek)

  readonly property var days: {
    if (page === "day") return [Model.dayStart(anchor)]
    var first = Model.weekOf(anchor, weekStart)
    return [0, 1, 2, 3, 4, 5, 6].map(function (n) { return Model.addDays(first, n) })
  }
  readonly property int month: new Date(anchor).getMonth()
  readonly property var monthDays: Model.monthWeeks(new Date(anchor).getFullYear(), month, weekStart)
  readonly property real rangeFrom: page === "month" ? monthDays[0][0] : days[0]
  readonly property real rangeTo: Model.addDays(page === "month" ? monthDays[5][6] : days[days.length - 1], 1)
  readonly property var occs: window.visible && store ? Model.occurrences(store.items, rangeFrom, rangeTo) : []

  readonly property string title: titled("MMMM", weekdayName(anchor, true) + " " + Qt.formatDate(new Date(anchor), "d MMMM yyyy"))
  // Where the window has no room for the whole of it.
  readonly property string shortTitle: titled("MMM", Qt.formatDate(new Date(anchor), "ddd d MMM"))

  function titled(name, day) {
    if (page === "day") return day
    var a = new Date(page === "month" ? anchor : days[0]), b = new Date(page === "month" ? anchor : days[6])
    if (a.getMonth() === b.getMonth()) return Qt.formatDate(a, name + " yyyy")
    return Qt.formatDate(a, a.getFullYear() === b.getFullYear() ? "MMM" : "MMM yyyy") + " – " + Qt.formatDate(b, "MMM yyyy")
  }

  // ---- a drag: what is carried, from where, and where the pointer is, in
  //      the window's terms (content)

  readonly property Item content: keys
  property bool dragging: false
  property var dragOcc: null
  property var dragSource: null
  property point dragPoint: Qt.point(0, 0)
  property point dragGrab: Qt.point(0, 0)
  property size dragSize: Qt.size(0, 0)
  property real dragDay: 0
  // For an event from the day before, the minutes it started before this one.
  property int dragBefore: 0
  // Where it was dropped, said by the target while the drop goes on.
  property var dropped: null
  // The item whose drag Esc called off: its press goes on, and must neither
  // take it up again nor open it when let go.
  property var refused: null

  SystemClock {
    id: minutes
    precision: SystemClock.Minutes
  }

  Loader {
    id: ownStore
    active: root.standalone
    source: "Calendars.qml"
  }

  // Set by the shell as the window is made; a window it never set one for
  // (qml-smoke) reads the calendar itself.
  Component.onCompleted: Qt.callLater(function () { root.standalone = root.service === null })

  // ---- lifecycle ----------------------------------------------------------

  function open(payloadJson) {
    closingFromHost = false
    var payload = {}
    try {
      payload = JSON.parse(String(payloadJson || "{}")) || {}
    } catch (e) {
      // An unparseable payload asks for nothing.
    }
    if (!service && shell && typeof shell.serviceFor === "function") service = shell.serviceFor(pluginId)
    if (store) {
      store.readZone()
      store.sync()
    }
    page = pages.some(function (p) { return p.id === payload.page }) ? payload.page : pages[0].id
    var day = Model.parseDayKey(payload.date)
    anchor = isNaN(day) ? today : day
    closeSheets()
    query = ""
    drawer = ""
    // Open already, on another workspace: it comes to this one. A window is
    // shown on the workspace it is opened on, so it is closed and opened anew.
    if (window.visible && elsewhere()) close()
    if (!window.visible) measureScreen()
    window.visible = true
    Qt.callLater(focusKeys)
  }

  // What the focused screen has room for.
  property size screenRoom: Qt.size(Style.space(1080), Style.space(720))
  function measureScreen() {
    var name = Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : ""
    var screen = Array.from(Quickshell.screens).filter(function (s) { return s.name === name })[0]
    if (screen) screenRoom = Qt.size(screen.width - Style.space(48), screen.height - Style.space(80))
  }

  function elsewhere() {
    // Asked only where there is a Hyprland: without one, Quickshell warns.
    if (!Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE")) return false
    var focused = Hyprland.focusedWorkspace
    return focused !== null && Util.onAnotherWorkspace(Hyprland.toplevels.values, window.title, focused.id)
  }

  function close() {
    closingFromHost = true
    window.visible = false
    closingFromHost = false
  }

  function requestClose() {
    if (shell && typeof shell.hide === "function") shell.hide(root.pluginId)
    else window.visible = false
  }

  // The keys to the window's own handler: given to the scope, they would go
  // back to the field or the sheet that had them last, closed or not.
  function focusKeys() {
    keyTarget.forceActiveFocus()
  }

  // A sheet closed: the keys are the window's again, unless another opened.
  function sheetClosed() {
    if (!editor.opened && !scope.opened && !accountSheet.opened && !calendarSheet.opened) focusKeys()
  }

  function closeSheets() {
    editor.opened = scope.opened = accountSheet.opened = calendarSheet.opened = false
  }

  // ---- reading ------------------------------------------------------------

  function clockSetting(name) {
    var config = shell ? shell.shellConfig : null
    var layout = config && config.bar && config.bar.layout ? config.bar.layout : {}
    for (var section in layout) {
      var list = Array.isArray(layout[section]) ? layout[section] : []
      for (var i = 0; i < list.length; i++)
        if (list[i] && list[i].id === "nova.clock" && list[i][name] !== undefined) return list[i][name]
    }
    return null
  }

  function clock(time) {
    return ClockFormat.timeOf(time, !twelveHour)
  }

  function hourLabel(hour) {
    return ClockFormat.hourOf(hour, !twelveHour)
  }

  // "MON", or "Monday".
  function weekdayName(time, long) {
    var name = labelLocale.dayName(new Date(time).getDay(), long ? Locale.LongFormat : Locale.ShortFormat)
    return long ? name : String(name).toUpperCase()
  }

  // When an occurrence is: "Tomorrow, 09:15–10:00", "Thu 7 Jan", "No day".
  function when(o) {
    if (o.item.kind === "task" && o.item.due === null) return "No day"
    var day = Model.dayStart(o.start)
    var name = day === today ? "Today" : day === Model.addDays(today, 1) ? "Tomorrow"
      : Qt.formatDate(new Date(day), new Date(day).getFullYear() === new Date(today).getFullYear() ? "ddd d MMM" : "ddd d MMM yyyy")
    if (o.item.kind === "task") return name + (o.item.dueTime ? ", " + clock(o.start) : "")
    return name + (o.item.allDay ? "" : ", " + clock(o.start) + "–" + clock(o.end))
  }

  function colorOf(item) {
    return store ? store.colorOf(item.calendar) : Commons.Color.accent
  }

  // The calendar a new item of <kind> goes in (Editor.qml).
  function calendarFor(kind) {
    return editor.calendarFor(kind)
  }

  function calendarName(id) {
    var c = store ? store.entry(id) : null
    return c ? c.name : ""
  }

  // ---- moving about -------------------------------------------------------

  function step(delta) {
    if (page === "month") {
      var d = new Date(anchor)
      anchor = Model.dayStart(new Date(d.getFullYear(), d.getMonth() + delta, 1, 12).getTime())
    } else {
      anchor = Model.addDays(anchor, (page === "day" ? 1 : 7) * delta)
    }
  }

  function showToday() {
    anchor = today
  }

  function showDay(day, pageWanted) {
    anchor = day
    page = pageWanted
  }

  // A result of the search: its day, in the day or the week, and it open.
  function showResult(o) {
    query = ""
    if (o.start > 0) showDay(Model.dayStart(o.start), page === "month" ? "week" : page)
    focusKeys()
    openItem(o)
  }

  function showFirst() {
    if (results.found.length) showResult(results.found[0])
  }

  function reveal(box) {
    if (viewLoader.item && viewLoader.item.reveal) viewLoader.item.reveal(box)
  }

  function addAccount() {
    accountSheet.add()
  }

  function manageAccount(account) {
    accountSheet.manage(account)
  }

  function editCalendar(entry) {
    calendarSheet.edit(entry)
  }

  // ---- dragging -----------------------------------------------------------

  function beginDrag(occ, source, grab, day) {
    if (dragging || !store || !store.loaded || occ.item.readOnly) return
    dragOcc = occ
    dragSource = source
    dragGrab = grab
    dragSize = Qt.size(source.width, source.height)
    dragDay = day || 0
    dragBefore = !occ.item.allDay && occ.start < dragDay ? Math.round((dragDay - occ.start) / Model.MINUTE) : 0
    dragPoint = source.mapToItem(keys, grab.x, grab.y)
    dragging = true
    // Out of the way of the days it is dragged to.
    drawer = ""
    proxy.Drag.active = true
  }

  function moveDrag(point) {
    if (dragging) dragPoint = point
  }

  // The target only says where it went; the calendar changes once the drag
  // is over, so the item made again from it is not the one being dragged.
  function endDrag() {
    if (!dragging) return
    dropped = null
    proxy.Drag.drop()
    var where = dropped
    var occ = dragOcc
    var fromDay = dragDay
    finishDrag()
    if (where) applyDrop(occ, fromDay, where)
  }

  function cancelDrag() {
    if (!dragging) return
    refused = dragSource
    proxy.Drag.cancel()
    finishDrag()
  }

  function finishDrag() {
    dragging = false
    dragOcc = null
    dragSource = null
    dropped = null
  }

  // <kind>: "time" at <minutes> on <day>, "allday" or "day" (a month's, which
  // keeps the time), or "undated", the tasks with no day.
  function dropAt(kind, day, minutes) {
    dropped = { kind: kind, day: day, minutes: minutes }
  }

  function applyDrop(o, fromDay, where) {
    var item = o.item
    if (item.kind === "task") {
      if (where.kind === "undated") {
        if (item.due !== null) store.moveTask(item.uid, null, item.calendar)
      } else if (where.kind === "time") {
        store.updateTask(item.uid, { due: Model.atMinutes(where.day, where.minutes), dueTime: true }, item.calendar)
      } else if (where.kind === "allday") {
        store.updateTask(item.uid, { due: where.day, dueTime: false }, item.calendar)
      } else if (item.due === null || Model.dayStart(item.due) !== where.day) {
        store.moveTask(item.uid, where.day, item.calendar)
      }
      return
    }
    if (where.kind === "undated") return
    var fields
    if (where.kind === "time") {
      var start = Model.atMinutes(where.day, where.minutes)
      fields = item.allDay ? { allDay: false, start: start, end: start + Model.HOUR }
        : { start: start, end: start + (o.end - o.start) }
      if (item.allDay && item.reminder !== null) fields.reminder = Model.DEFAULT_REMINDER
    } else if (where.kind === "allday" && !item.allDay) {
      fields = { allDay: true, start: where.day, end: Model.addDays(where.day, 1) }
      if (item.reminder !== null) fields.reminder = 9 * Model.HOUR
    } else {
      var moved = Model.daysBetween(fromDay || o.start, where.day)
      fields = { start: Model.addDays(o.start, moved), end: Model.addDays(o.end, moved) }
    }
    if (fields.allDay === undefined && fields.start === o.start && fields.end === o.end) return
    changeEvent(o, fields)
  }

  // ---- changing -----------------------------------------------------------

  function openItem(o) {
    editor.edit(o)
  }

  function newEvent(start, end, allDay) {
    drawer = ""
    editor.create("event", start, end, allDay)
  }

  // The next hour today, in this week or month; nine on the day on screen.
  function newEventNow() {
    var inView = today >= rangeFrom && today < rangeTo
    var start = Model.atMinutes(inView ? today : anchor, inView ? Math.min(23, new Date(now).getHours() + 1) * 60 : 9 * 60)
    newEvent(start, start + Model.HOUR, false)
  }

  function toggleTask(item) {
    if (store && !item.readOnly) store.updateTask(item.uid, { done: !item.done }, item.calendar)
  }

  function resizeEvent(o, end) {
    changeEvent(o, { end: end })
  }

  // A new item in the calendar the editor chose; one changed, then moved into
  // the calendar chosen for it, every time of it.
  function saveItem(o, kind, fields) {
    if (!store) return
    if (o === null) {
      if (kind === "event") store.addEvent(fields)
      else store.addTask(fields)
      return
    }
    var to = fields.calendar
    delete fields.calendar
    var from = o.item.calendar
    var move = function () { if (to !== undefined) root.store.moveItem(o.uid, from, to) }
    if (Object.keys(fields).length === 0) return move()
    if (kind === "event") return changeEvent(o, fields, move)
    store.updateTask(o.uid, fields, from)
    move()
  }

  function deleteItem(o) {
    if (!store) return
    var from = o.item.calendar
    if (o.item.kind === "task") store.deleteTask(o.uid, from)
    else if (o.recurring) askScope(true, function (which) { root.store.deleteEvent(o.uid, o.instance, which, from) })
    else store.deleteEvent(o.uid, o.instance, "all", from)
  }

  // One time of a repeating event, or all of them: asked, unless the change
  // is to how it repeats, which is the series'. <then>, once it is made.
  function changeEvent(o, fields, then) {
    if (!o.recurring || fields.repeat !== undefined) return applyChange(o, fields, "all", then)
    // A rule another program set (the 15th of each month, until June), or
    // times listed one by one, are not ones this calendar moves, so a new
    // time is for this time of it only.
    var series = store.items.filter(function (i) {
      return i.uid === o.uid && i.calendar === o.item.calendar && i.recurrenceId === null && (i.rrule !== null || i.rdates.length > 0)
    })[0]
    var moved = (fields.start !== undefined && fields.start !== o.start) || (fields.allDay !== undefined && fields.allDay !== o.item.allDay)
    var fixed = moved && series !== undefined && (series.rdates.length > 0 || Model.repeatPreset(series.rrule, series.start) === "custom")
    askScope(false, function (which) { root.applyChange(o, fields, which, then) }, fixed)
    scopeEditing = then !== undefined
  }

  function applyChange(o, fields, which, then) {
    store.updateEvent(o.uid, o.instance, which === "all" ? Model.forAll(o, fields) : fields, which, o.item.calendar)
    if (then) then()
  }

  property var scopeAction: null
  // Asked for what the editor was saving: taken back, it opens again as it
  // was, with all that was typed.
  property bool scopeEditing: false

  function askScope(deleting, action, thisOnly) {
    scopeAction = action
    scopeEditing = false
    scope.deleting = deleting
    scope.thisOnly = thisOnly === true
    scope.opened = true
  }

  function answerScope(which) {
    var action = scopeAction
    scopeAction = null
    scope.opened = false
    if (action && which) action(which)
    else if (scopeEditing) editor.opened = true
  }

  // ---- window -------------------------------------------------------------

  function press(event) {
    var text = event.text.toLowerCase()
    var chord = event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)
    if (event.key === Qt.Key_Escape) {
      if (dragging) cancelDrag()
      else if (drawer !== "") drawer = ""
      else if (query !== "") query = ""
      else requestClose()
    } else if ((event.key === Qt.Key_F && (event.modifiers & Qt.ControlModifier)) || (text === "/" && !chord)) header.search()
    else if (chord) return false
    else if (event.key === Qt.Key_Left || event.key === Qt.Key_PageUp || text === "h") step(-1)
    else if (event.key === Qt.Key_Right || event.key === Qt.Key_PageDown || text === "l") step(1)
    else if (text === "t") showToday()
    else if (text === "w") page = "week"
    else if (text === "d") page = "day"
    else if (text === "m") page = "month"
    else if (text === "n") newEventNow()
    else return false
    return true
  }

  FloatingWindow {
    id: window
    title: "Calendar"
    color: Commons.Color.background
    implicitWidth: Math.min(Style.space(root.sidebarDue ? 1240 : 1080), root.screenRoom.width)
    implicitHeight: Math.min(Style.space(720), root.screenRoom.height)
    minimumSize: Qt.size(Math.min(Style.space(480), root.screenRoom.width), Math.min(Style.space(440), root.screenRoom.height))

    onVisibleChanged: {
      if (visible) return
      root.cancelDrag()
      root.closeSheets()
      if (!root.closingFromHost && root.shell && typeof root.shell.hide === "function") root.shell.hide(root.pluginId)
    }

    FocusScope {
      id: keys
      anchors.fill: parent
      focus: true
      Keys.onPressed: function (event) { event.accepted = root.press(event) }

      Item {
        id: keyTarget
        focus: true
      }

      Header {
        id: header
        width: parent.width
        calendar: root
      }
      Rule {
        id: rule
        anchors.top: header.bottom
        width: parent.width
      }

      Item {
        id: under
        anchors.top: rule.bottom
        anchors.bottom: parent.bottom
        width: parent.width
        clip: true

        Loader {
          id: viewLoader
          x: side.taken
          width: parent.width - side.taken - tasks.taken
          height: parent.height
          active: window.visible
          sourceComponent: root.page === "month" ? monthView : weekView
        }

        Component {
          id: weekView
          WeekView { calendar: root }
        }
        Component {
          id: monthView
          MonthView { calendar: root }
        }

        SearchResults {
          id: results
          visible: root.query.trim() !== ""
          x: side.taken
          width: parent.width - x
          height: parent.height
          z: 10
          calendar: root
          query: root.query
        }

        // Under a pane that is over the calendar.
        Rectangle {
          anchors.fill: parent
          z: 14
          visible: opacity > 0
          opacity: root.drawer === "" ? 0 : 1
          color: Qt.alpha(Commons.Color.background, 0.7)
          Behavior on opacity { NumberAnimation { duration: Style.motion.quick } }
          MouseArea {
            anchors.fill: parent
            onClicked: root.drawer = ""
            onWheel: function (wheel) { wheel.accepted = true }
          }
        }

        SidePane {
          id: side
          calendar: root
          width: Math.min(root.sideWidth, parent.width - Style.space(40))
          height: parent.height
          shown: root.sidebar
          over: !root.sidebarFits
          CalendarList { anchors.fill: parent; calendar: root }
        }
        SidePane {
          id: tasks
          calendar: root
          atRight: true
          width: Math.min(root.tasksWidth, parent.width - Style.space(40))
          height: parent.height
          shown: root.tasksShown
          over: !root.tasksFit
          TaskList { anchors.fill: parent; calendar: root }
        }
      }

      // What is being dragged, under the pointer.
      Rectangle {
        id: proxy
        visible: root.dragging
        x: root.dragPoint.x - root.dragGrab.x
        y: root.dragPoint.y - root.dragGrab.y
        width: root.dragSize.width
        height: root.dragSize.height
        z: 30
        radius: Style.smallRadius
        color: Qt.alpha(tint, 0.4)
        border.width: Style.spacing.hairline
        border.color: tint
        Drag.keys: ["nova-calendar"]
        Drag.hotSpot: root.dragGrab
        readonly property color tint: root.dragOcc ? root.colorOf(root.dragOcc.item) : Commons.Color.accent

        Words {
          x: Style.space(8)
          y: Style.space(3)
          width: parent.width - x - Style.space(4)
          text: root.dragOcc ? root.dragOcc.item.title || (root.dragOcc.item.kind === "task" ? "Task" : "Event") : ""
          font.pixelSize: Style.font.caption
          font.bold: true
        }
      }

      Editor {
        id: editor
        calendar: root
        onOpenedChanged: Qt.callLater(root.sheetClosed)
      }
      AccountSheet {
        id: accountSheet
        calendar: root
        onOpenedChanged: Qt.callLater(root.sheetClosed)
      }
      CalendarSheet {
        id: calendarSheet
        calendar: root
        onOpenedChanged: Qt.callLater(root.sheetClosed)
      }

      // This time of a repeating event, or every time?
      Card {
        id: scope
        property bool deleting: false
        property bool thisOnly: false
        title: deleting ? "Delete a Repeating Event" : "Change a Repeating Event"
        cardWidth: Style.space(400)
        onOpenedChanged: Qt.callLater(root.sheetClosed)
        onCanceled: root.answerScope("")
        Keys.onReturnPressed: root.answerScope("this")
        Keys.onEnterPressed: root.answerScope("this")

        Words {
          width: parent.width
          text: scope.thisOnly ? "It repeats as another program set it, so only this time can move."
            : scope.deleting ? "Delete only this time, or every time it repeats?" : "Change only this time, or every time it repeats?"
          wrapMode: Text.Wrap
        }

        buttons: Row {
          anchors.right: parent.right
          spacing: Style.space(8)
          Button {
            tabStop: true
            text: "Cancel"
            bordered: true
            onClicked: root.answerScope("")
          }
          Button {
            visible: !scope.thisOnly
            tabStop: true
            text: "All Events"
            bordered: true
            onClicked: root.answerScope("all")
          }
          Button {
            tabStop: true
            text: "This Event"
            bordered: true
            selected: true
            onClicked: root.answerScope("this")
          }
        }
      }
    }
  }
}
