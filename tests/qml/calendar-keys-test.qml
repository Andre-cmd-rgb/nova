// stub: bin/nova-calendar-sync nova-calendar-sync
import QtQuick
import QtTest
import Quickshell
import "lib"
import "plugins/calendar" as Calendar
import "plugins/calendar/Model.js" as Model

// The calendar by its keys alone, as a person types them: Tab to an event,
// Return to open it, Esc back; Space ticks a task; Delete asks about a
// repeating event, and Esc then only takes the question back; / searches, and
// Return opens the first found.
ShellRoot {
  id: test

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  function local(y, m, d, h) { return new Date(y, m - 1, d, h || 0).getTime() }

  Waiter { id: waiter }
  TestEvent { id: typing }

  Calendar.Panel { id: cal }

  property string meet: ""
  property string gym: ""
  property string task: ""

  function window() {
    for (let i = 0; i < cal.data.length; i++)
      if (cal.data[i] && cal.data[i].contentItem !== undefined) return cal.data[i]
    return null
  }

  function find(ok) {
    function walk(item) {
      if (ok(item)) return item
      for (let i = 0; i < item.children.length; i++) {
        const found = walk(item.children[i])
        if (found) return found
      }
      return null
    }
    return walk(window().contentItem)
  }

  function focused() { return cal.content.Window.window.activeFocusItem }

  function key(code, modifiers) { typing.keyClick(code, modifiers || Qt.NoModifier, -1) }

  // Tab until <uid>'s mark has the keys.
  function tabTo(uid) {
    for (let i = 0; i < 80; i++) {
      key(Qt.Key_Tab)
      const item = focused()
      if (item && item.occ && item.occ.uid === uid) return true
    }
    return false
  }

  function item(uid) { return cal.store.items.filter(i => i.uid === uid)[0] }

  Component.onCompleted: waiter.when(() => cal.store && cal.store.loaded, "the calendar is read", begin)

  function begin() {
    meet = cal.store.addEvent({ title: "Meet", start: local(2026, 10, 28, 10), end: local(2026, 10, 28, 11), repeat: "none", reminder: null })
    gym = cal.store.addEvent({ title: "Gym", start: local(2026, 10, 27, 18), end: local(2026, 10, 27, 19), repeat: "weekly", reminder: null })
    task = cal.store.addTask({ title: "Pay", due: null })
    cal.open(JSON.stringify({ date: "2026-10-28" }))
    waiter.when(() => cal.content.Window.window && cal.content.Window.window.active && cal.content.activeFocus && find(i => i.occ && i.occ.uid === gym),
      "the window has the keys", opening)
  }

  function opening() {
    const editor = find(i => i.keptStart !== undefined)
    check(tabTo(meet), "Tab reaches an event")
    key(Qt.Key_Return)
    check(editor.opened && editor.occ.uid === meet, "Return opens it")
    key(Qt.Key_Escape)
    waiter.when(() => !editor.opened && !editor.activeFocus, "Esc closes it", () => {
      key(Qt.Key_D)
      check(cal.page === "day", "and the keys are the window's again: D is the day")
      key(Qt.Key_W)
      waiter.when(() => find(i => i.occ && i.occ.uid === gym), "W is the week", ticking)
    })
  }

  function ticking() {
    check(tabTo(task), "Tab reaches a task")
    key(Qt.Key_Space)
    check(item(task).done, "Space ticks it")
    waiter.when(() => cal.content.activeFocus, "the keys stay in the window", deleting)
  }

  function deleting() {
    check(tabTo(gym), "Tab reaches a repeating event")
    key(Qt.Key_Delete)
    const scope = find(i => i.thisOnly !== undefined)
    check(scope.opened && scope.deleting, "Delete asks: this time, or all of them")
    waiter.stays(() => scope.opened && scope.activeFocus, "the question has the keys", () => {
      key(Qt.Key_Escape)
      check(!scope.opened && window().visible && item(gym) !== undefined, "Esc takes the question back: the window stays, and the event")
      waiter.when(() => cal.content.activeFocus && !scope.activeFocus, "the keys are the window's again", searching)
    })
  }

  function searching() {
    const editor = find(i => i.keptStart !== undefined)
    key(Qt.Key_Slash)
    key(Qt.Key_X)
    key(Qt.Key_Escape)
    key(Qt.Key_D)
    check(cal.query === "" && cal.page === "day", "Esc leaves the search, and the keys are the window's again")
    key(Qt.Key_W)
    key(Qt.Key_Slash)
    for (const code of [Qt.Key_M, Qt.Key_E, Qt.Key_E]) key(code)
    check(cal.query.toLowerCase() === "mee", "/ searches")
    key(Qt.Key_Return)
    check(cal.query === "" && editor.opened && editor.occ.uid === meet, "Return opens the first found")
    editor.opened = false
    waiter.when(() => !editor.activeFocus, "it closes", () => {
      key(Qt.Key_Escape)
      check(!window().visible, "Esc with nothing open closes the window")
      console.log("DONE")
      Qt.quit()
    })
  }
}
