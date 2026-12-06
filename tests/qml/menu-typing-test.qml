// platform: wayland
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/menu"

// The menu's list as a search is typed into, a key at a time, and taken back:
// a row still listed keeps its delegate, rather than every row being made
// again at each key; the rows stand in the order the search gives them, the
// cursor's lit, the list at its top; and the answer to a sum is the same row
// as the sum changes, with the new answer on it.
ShellRoot {
  id: test

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  Waiter { id: waiter }

  // The menu, once its file is there: one not there yet is not watched.
  Loader {
    id: loader
    active: false
    sourceComponent: Menu {}
  }
  readonly property var menu: loader.item

  // The menu's window, once it is there.
  property var window: null

  function windowOf(menu) {
    for (let i = 0; i < menu.data.length; i++)
      if (menu.data[i] && menu.data[i].list !== undefined) return menu.data[i]
    return null
  }

  // The delegates laid out, by their row's key, and whether each shows its
  // row: its label, its place, lit where the cursor is.
  function delegates() {
    const list = window.list
    list.forceLayout()
    const made = new Map()
    let right = true
    for (let i = 0; i < menu.rows.length; i++) {
      const row = list.itemAtIndex(i)
      if (!row) continue
      made.set(menu.rows[i].key, row)
      right = right && row.label === menu.rows[i].label && row.index === i && row.lit === (i === menu.cursor)
    }
    return { made: made, right: right && made.size > 0 }
  }

  // Types <steps> one after another; each must keep the delegates of the
  // rows it still lists, and show its rows.
  function typed(steps) {
    const wrong = []
    let kept = 0
    let before = delegates().made
    for (const step of steps) {
      menu.filter(step)
      const now = delegates()
      for (const [key, row] of now.made) {
        if (!before.has(key)) continue
        if (before.get(key) === row) kept += 1
        else wrong.push(step + ": " + key + " made again")
      }
      if (!now.right) wrong.push(step + ": rows not as listed")
      if (window.list.contentY !== window.list.originY) wrong.push(step + ": not at the top")
      before = now.made
    }
    return { wrong: wrong, kept: kept }
  }

  // Nova's menu.jsonc, as the user's: the test has no NOVA_PATH.
  Process {
    running: true
    command: ["sh", "-c", 'mkdir -p "$HOME/.config/nova" && cp "$1" "$HOME/.config/nova/menu.jsonc"', "sh",
      Quickshell.env("TEST_PLUGINS") + "/../../default/menu.jsonc"]
    onExited: {
      loader.active = true
      test.window = test.windowOf(test.menu)
      test.menu.open("{}")
      waiter.when(() => test.menu.rows.length > 3 && test.window.list.count === test.menu.rows.length, "the menu lists its rows", test.searched)
    }
  }

  function searched() {
    const typing = typed(["s", "se", "set", "sett", "setti", "settin", "setting", "settings"])
    check(typing.wrong.length === 0 && typing.kept >= 10,
      "typing a search keeps each row still listed as it was, in the search's order, the cursor's row lit (" + typing.kept + " kept; " + typing.wrong.slice(0, 4).join("; ") + ")")
    const back = typed(["setting", "settin", "setti", "sett", "set", "se", "s", ""])
    check(back.wrong.length === 0 && back.kept >= 10,
      "and so does taking it back, to the menu (" + back.kept + " kept; " + back.wrong.slice(0, 4).join("; ") + ")")
    menu.filter("2*3")
    const answer = delegates().made.get("answer")
    menu.filter("2*34")
    const next = delegates().made.get("answer")
    check(answer && answer === next && next.label === "68" && menu.cursor === 0 && next.lit,
      "a sum's answer is the same row as the sum changes, with the new answer, lit")
    console.log("DONE")
    Qt.quit()
  }
}
