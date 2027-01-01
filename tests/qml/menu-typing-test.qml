// platform: wayland
// warns: QWaylandTextInputv3
// stub: bin/nova-power-profile nova-power-profile
import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/menu"
import qs.Commons as Commons

// The menu as it is opened and typed into: it is drawn as soon as an empty
// window would be, and its results within a frame or two of a letter, with the
// apps of a full computer. And its list as a search is typed, a key at a time,
// and taken back: a row still listed keeps its delegate, rather than every row
// being made again at each key; the rows stand in the order the search gives
// them, the cursor's lit, the list at its top; and the answer to a sum is the
// same row as the sum changes, with the new answer on it. What is typed is in a
// real field, whose caret moves; and Return held down does one thing only. A
// name in another script leaves the lines of its row where they are, and the
// first key the card, with the largest text too.
ShellRoot {
  id: test

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  Waiter { id: waiter }

  // The menu, once its file is there: one not there yet is not watched.
  Component {
    id: made
    Menu {}
  }
  property Item stage: Item {}
  property var menu: null

  // The apps of a full computer.
  readonly property var library: ({
    apps: Array.from({ length: 180 }, (none, i) => {
      const first = ["Sound", "Photo", "Code", "Mail", "Seti", "Disk", "Word", "Game", "Chat"][i % 9]
      return { id: "app" + i, name: first + " Studio " + i, line: "An app", icon: "", words: ["tool", "editor", "viewer", "settings" + i], run: ["true"] }
    }).concat([{ id: "arabic", name: "محرر الصور", line: "An app", icon: "", words: [], run: ["true"] }]),
    iconSource: icon => "",
    removable: id => true,
    launch: app => {},
    scanner: Quickshell.env("TEST_PLUGINS") + "/../services/app-library"
  })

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
      test.menu = made.createObject(test.stage, { shell: { appLibrary: test.library } })
      test.window = test.windowOf(test.menu)
      waiter.when(() => test.menu.ready, "the menu reads its files", test.opened)
    }
  }

  // ------------------------------------------------------------------ speed

  // From the call the key makes to the frame that shows it, eight times over,
  // the first one, which makes everything, among them. CI draws without a
  // graphics card, and the computer is busy: an empty window of the same size
  // is timed beside it, and the menu's own share is what it takes more.
  property var opening: []
  property var typing: []
  property var bare: []
  property var asked: null

  PanelWindow {
    id: empty
    visible: false
    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    Rectangle { id: sheet; anchors.fill: parent; color: "black" }
  }

  component Frames: Connections {
    function onFrameSwapped() {
      if (!test.asked || test.asked.window !== target) return
      const asked = test.asked
      test.asked = null
      asked.into.push(Date.now() - asked.at)
      Qt.callLater(asked.then)
    }
  }
  Frames { target: test.window ? test.window.card.Window.window : null }
  Frames { target: sheet.Window.window }

  // <act> shows something new in the window <item> is in.
  function timed(into, item, act, then) {
    const at = Date.now()
    asked = null
    act()
    asked = { at: at, window: item.Window.window, into: into, then: then }
  }

  function middle(times) { return times.slice().sort((a, b) => a - b)[Math.floor(times.length / 2)] }

  function opened() {
    timed(bare, sheet, () => empty.visible = true, () => {
      empty.visible = false
      rest.then = opens
      rest.restart()
    })
  }

  function opens() {
    timed(opening, window.card, () => menu.open("{}"), () => {
      const letters = ["s", "c", "set", "p"]
      timed(typing, window.card, () => menu.filter(letters[typing.length % letters.length]), () => {
        menu.close()
        if (opening.length < 8) {
          rest.then = opened
          return rest.restart()
        }
        const most = middle(bare) + 25
        check(middle(opening) < most, "the menu is drawn as soon as a window can be (" + opening.join(", ") + " ms; an empty one " + bare.join(", ") + " ms)")
        check(middle(typing) < most, "and so is what a letter finds (" + typing.join(", ") + " ms)")
        menu.open("{}")
        waiter.when(() => menu.rows.length > 3 && window.list.count === menu.rows.length, "the menu lists its rows", searched)
      })
    })
  }

  // Closed, a window is taken off the screen before the next is opened.
  Timer {
    id: rest
    property var then: null
    interval: 100
    onTriggered: then()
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
    menu.filter("")
    input.parent = window.contentItem
    const focused = () => window.card.Window.window.activeFocusItem
    waiter.when(() => focused() && focused().cursorPosition !== undefined, "the search has the keys", edited)
  }

  // ------------------------------------------------------------------- the field

  // QtTest's key presses, to the menu's window.
  TestCase {
    id: input
    name: "input"
    when: false
  }

  function keys(...pressed) { for (const key of pressed) input.keyClick(key) }

  function edited() {
    keys("t", "e", "r", "m", "s")
    check(menu.typed === "terms", "letters are searched as they are typed (" + menu.typed + ")")
    keys(Qt.Key_Left, Qt.Key_Left, Qt.Key_Left, Qt.Key_Backspace, "i")
    check(menu.typed === "tirms", "the arrows move the caret, and a letter goes where it is (" + menu.typed + ")")
    keys(Qt.Key_Delete)
    check(menu.typed === "tims" && !menu.asking, "where Delete takes out the next letter (" + menu.typed + ")")
    keys(Qt.Key_End, Qt.Key_Backspace)
    check(menu.typed === "tim", "End goes back to the end (" + menu.typed + ")")
    input.keyClick(Qt.Key_A, Qt.ControlModifier)
    keys("x")
    check(menu.typed === "x", "Ctrl+A is all of it, which a letter takes the place of (" + menu.typed + ")")
    input.keyClick(Qt.Key_X, Qt.AltModifier)
    check(menu.typed === "x", "a letter with Alt is no text (" + menu.typed + ")")
    keys(Qt.Key_Escape)
    check(menu.typed === "" && menu.opened, "Escape clears it")
    held()
  }

  function held() {
    const enter = held => menu.press({ key: Qt.Key_Return, modifiers: Qt.NoModifier, text: "\r", isAutoRepeat: held })
    menu.filter("shut down")
    enter(false)
    check(menu.here === "system.shutdown" && menu.opened, "Return on Shut Down asks (" + menu.here + ")")
    enter(true)
    check(menu.here === "system.shutdown" && menu.opened, "and held down does not answer")
    written()
  }

  // --------------------------------------------------------------- what it looks like

  // Where the base lines of the first row's two texts are, where it is <label>'s.
  function lines(label) {
    window.list.forceLayout()
    const row = window.list.itemAtIndex(0)
    const found = []
    const look = item => {
      if (item.elide !== undefined && (item.text === row.label || item.text === row.line)) found.push(item.mapToItem(row, 0, item.baselineOffset).y)
      for (const child of item.children) look(child)
    }
    if (row && row.label === label) look(row)
    return found
  }

  function written() {
    menu.enter("root")
    menu.filter("sound studio 0")
    waiter.when(() => lines("Sound Studio 0").length === 2, "an app has two lines", () => {
      const usual = lines("Sound Studio 0")
      menu.filter("محرر")
      waiter.when(() => lines("محرر الصور").length === 2, "one with an Arabic name too", () => {
        const arabic = lines("محرر الصور")
        check(arabic.every((y, i) => Math.abs(y - usual[i]) < 1), "both where any other app's are (" + arabic.join(", ") + "; " + usual.join(", ") + ")")
        menu.close()
        large()
      })
    })
  }

  function large() {
    Commons.Color.shellValues = Object.assign({}, Commons.Color.shellValues, { "font.base-size": "24" })
    menu.open("{}")
    waiter.when(() => window.visible && window.height > 0 && window.list.count === menu.rows.length, "the menu opens with the largest text", () => {
      const top = window.top
      menu.edit("s")
      check(window.top === top, "and its card stays where it is at the first key (" + window.top + ", " + top + ")")
      console.log("DONE")
      Qt.quit()
    })
  }
}
