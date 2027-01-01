// platform: wayland
// warns: HYPRLAND_INSTANCE_SIGNATURE
import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import qs.Ui
import "lib"
import "plugins/bar" as Parts

// The real bar on a real screen, and then on two, with widgets of the test's
// own: it is there once it is shown, its widgets in it; a change of shell.json
// keeps the widgets that stay; a widget is clicked and dragged; panels open one
// at a time and by their keys; the keys go along the bar; the bar is tucked
// away; what a command asks reaches the right copy; and a user's command runs
// once for every screen.
ShellRoot {
  id: test

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    check(ok, what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  Waiter {
    id: waiter
    seconds: 8
  }

  TestCase {
    id: input
    name: "input"
    when: false
  }

  // Runs <words>, then <then>(what it printed).
  Process {
    id: command
    property var then: null
    function go(words, next) {
      then = next
      exec(words)
    }
    stdout: StdioCollector { id: printed }
    onExited: code => {
      if (code !== 0) test.check(false, command.command.join(" ") + " exits " + code)
      Qt.callLater(then, printed.text.trim())
    }
  }

  function ipc(words, then) {
    command.go(["qs", "ipc", "--pid", String(Quickshell.processId)].concat(words), then)
  }

  // ------------------------------------------------------- the widgets

  component Block: BarWidget {
    id: block
    property int clicks: 0
    property int refreshed: 0
    function refresh() { refreshed++ }
    implicitWidth: 60
    implicitHeight: thickness

    BarButton {
      anchors.fill: parent
      bar: block.bar
      text: block.widgetId
      onClicked: block.clicks++
    }
  }

  component Card: Block {
    id: card
    property bool opened: false
    onClicksChanged: open()
    function open() { bar.claimPopup(card, true); opened = true }
    function close() { bar.claimPopup(card, false); opened = false }
    function stateIpc() { return QsWindow.window.screen.name }
  }

  Component { id: blocks; Block {} }
  Component { id: cards; Card {} }

  readonly property string exec: "echo ran >>\"$HOME/runs\"; echo '{\"text\":\"91%\",\"class\":\"active\"}'"
  property var moves: []

  function config(left, right) {
    return { layout: { left: left, center: [{ id: "peek" }, { id: "nova.clock" }], right: right } }
  }

  Parts.Bar {
    id: bar
    shown: false
    focusedScreen: "HEADLESS-1"
    shell: ({ registry: { move: (id, place) => { test.moves = test.moves.concat([[id, place]]) } } })
    widgets: ({
      a: { component: blocks }, b: { component: blocks }, peek: { component: blocks },
      "nova.clock": { component: cards }, one: { component: cards }, two: { component: cards }, "nova.monitor": { component: cards }
    })
    config: test.config([{ id: "a" }, { id: "b" }], [{ id: "one" }, { id: "two" }, { id: "gone" }, { id: "disk", exec: test.exec }])
  }

  function slotsOn(screen) {
    return bar.slots.filter(slot => slot.screenName === screen && slot.drawn)
  }

  // Whether <count> widgets are there, and laid out.
  function laid(screen, count) {
    const xs = slotsOn(screen).map(slot => slot.mapToItem(null, 0, 0).x)
    return xs.length === count && new Set(xs).size === count
  }

  function slot(id) {
    return slotsOn("HEADLESS-1").find(slot => slot.widgetId === id)
  }

  // The widgets a screen shows, from left to right.
  function row(screen) {
    return slotsOn(screen).map(slot => ({ id: slot.widgetId, x: slot.mapToItem(null, 0, 0).x })).sort((a, b) => a.x - b.x).map(at => at.id)
  }

  function runs() {
    runsFile.reload()
    return runsFile.text().split("\n").filter(line => line !== "").length
  }

  FileView {
    id: runsFile
    path: Quickshell.env("HOME") + "/runs"
    blockAllReads: true
    printErrors: false
  }

  // --------------------------------------------------------- the steps

  readonly property bool up: bar.slots.length > 0 && bar.slots[0].QsWindow.window?.backingWindowVisible === true

  // As the shell shows it once the desktop's picture is there (shell.qml).
  Component.onCompleted: waiter.when(() => bar.slots.filter(slot => slot.widget).length === 7, "its widgets are made", () =>
    waiter.stays(() => !up, "until it is shown there is no bar, not an empty one either", () => {
      bar.shown = true
      waiter.when(() => up && laid("HEADLESS-1", 7), "the bar is up", layouts)
    }))

  function layouts() {
    same(row("HEADLESS-1"), ["a", "b", "peek", "nova.clock", "one", "two", "disk"], "each widget in its place, and nothing for an id of no widget")
    const clock = slot("nova.clock")
    check(Math.abs(clock.mapToItem(null, clock.width / 2, 0).x - 640) <= 0.5, "the clock in the exact middle")
    const before = [bar.copiesOf("a")[0], bar.copiesOf("b")[0], bar.copiesOf("one")[0]]
    bar.config = config([{ id: "b" }, { id: "a", size: 2 }], [{ id: "one" }, { id: "nova.monitor" }, { id: "two" }, { id: "disk", exec: exec }])
    waiter.when(() => laid("HEADLESS-1", 8) && row("HEADLESS-1").slice(0, 2).join() === "b,a", "the bar follows shell.json", () => {
      check(bar.copiesOf("a")[0] === before[0] && bar.copiesOf("b")[0] === before[1] && bar.copiesOf("one")[0] === before[2],
        "with the layout changed, the widgets that stay are kept, not made anew")
      same(before[0].settings, { size: 2 }, "and have their new settings")
      pointer()
    })
  }

  function pointer() {
    const sections = slot("a").sections
    const middle = id => { const at = slot(id); return at.mapToItem(sections, at.width / 2, at.height / 2) }
    const from = middle("a"), to = middle("two")
    input.mouseClick(sections, from.x, from.y)
    check(slot("a").widget.clicks === 1, "a click on a widget is the widget's")
    input.mousePress(sections, from.x, from.y)
    for (let i = 1; i <= 10; i++) input.mouseMove(sections, from.x + (to.x + 20 - from.x) * i / 10, from.y, -1, Qt.LeftButton)
    check(sections.dragged === slot("a") && sections.beside === slot("two") && sections.after, "dragged along the bar, it would land beside the widget under it")
    sections.follow(Qt.point(to.x, 300))
    check(sections.beside === null, "  and off the bar nowhere")
    sections.follow(Qt.point(to.x + 20, from.y))
    input.mouseRelease(sections, to.x + 20, from.y)
    waiter.when(() => moves.length > 0, "the move is saved", () => {
      same(moves, [["a", { fromSection: "left", fromIndex: 1, section: "right", index: 3 }]], "let go, the move is saved in shell.json")
      check(slot("a").widget.clicks === 1 && sections.dragged === null, "and is no click")
      panels()
    })
  }

  function panels() {
    const opened = () => ["nova.clock", "one", "nova.monitor", "two"].filter(id => bar.panelOpen(id))
    same([bar.panelAt("right", 1), bar.panelAt("right", "3"), bar.panelAt("right", 4), bar.panelAt("left", 1)], ["one", "two", "", ""],
      "the keys count a section's panels")
    check(bar.openPanel("one") && !bar.openPanel("a") && !bar.openPanel("gone"), "a panel opens by its id, a widget without one does not")
    const empty = slot("two").widget
    empty.visible = false
    check(!bar.openPanel("two") && bar.panelOpen("one"), "nor does one of a widget with nothing to show")
    empty.visible = true
    same(opened(), ["one"], "the panel is open")
    bar.openPanel("nova.clock")
    same(opened(), ["nova.clock"], "another takes its place")
    bar.openPanel("two")
    check(bar.nextPanel(slot("two").widget, 1), "Tab goes on to the next one")
    same(opened(), ["one"], "  from the last to the first")
    bar.nextPanel(slot("one").widget, -1)
    same(opened(), ["two"], "  and back")
    bar.closePanel("two")
    check(opened().length === 0 && bar.popup === null, "closed, none is open")
    ipc(["call", "nova.monitor", "state"], said => {
      same(said, "HEADLESS-1", "a command reaches a widget")
      ipc(["call", "nova.monitor", "brightness", "40"], said => {
        same(said, "", "and one the widget does not know does nothing")
        ipc(["call", "nova.bar", "keys"], () => byKeys())
      })
    })
  }

  // As Super+B opens it.
  function byKeys() {
    const card = bar.keys.data.find(child => child.host === bar.keys)
    const on = () => bar.keys.lit?.parent.widgetId ?? ""
    const press = key => { input.keyClick(key); return on() }
    const held = then => waiter.when(() => card.keys.activeFocus, "the bar has the keys", then)
    held(() => {
      input.parent = card.contentItem
      same(on(), "one", "the keys go to the bar, to the first widget on its right")
      check(bar.peeks(slot("peek").widget), "  and the middle shows what it hides")
      same([Qt.Key_Left, Qt.Key_Left, Qt.Key_Left, Qt.Key_Left, Qt.Key_Left, Qt.Key_Right, Qt.Key_Tab].map(press),
        ["nova.clock", "peek", "a", "b", "disk", "b", "a"], "the arrows and Tab go along all of it, and round")
      const clicks = slot("a").widget.clicks
      same([press(Qt.Key_Down), slot("a").widget.clicks - clicks], ["a", 0], "Down does nothing on a widget with nothing to open")
      same([press(Qt.Key_Return), slot("a").widget.clicks - clicks, bar.popup], ["", 1, null], "Return clicks one, and leaves the bar")
      check(!card.open && !bar.peeks(slot("peek").widget), "  which is then as it was")
      bar.keys.open()
      held(() => {
        press(Qt.Key_Down)
        check(slot("one").widget.opened && bar.popup === slot("one").widget && !bar.keys.opened, "Down opens a widget's panel, in the place of the cursor")
        bar.closePanel("one")
        bar.keys.open()
        held(() => {
          same([press(Qt.Key_Escape), bar.popup], ["", null], "Escape leaves the bar")
          bar.keys.open()
          const under = slot("one").widget
          under.visible = false
          check(!bar.keys.opened, "and so does the widget under the cursor as it goes")
          under.visible = true
          tuck()
        })
      })
    })
  }

  function tuck() {
    const strip = slot("a").sections.QsWindow.window
    const flag = Quickshell.env("HOME") + "/.local/state/nova/toggles/bar-off"
    command.go(["sh", "-c", 'mkdir -p "${1%/*}" && touch "$1"', "sh", flag], () => ipc(["call", "nova.bar", "syncHidden"], () =>
      waiter.when(() => bar.tucked, "the bar hides", () => {
        check(strip.visible && strip.margins.top === -bar.thickness && strip.exclusionMode === ExclusionMode.Ignore,
          "a hidden bar is past the screen's edge, and its room is the windows'")
        bar.keys.open()
        check(strip.margins.top === 0 && strip.exclusionMode === ExclusionMode.Ignore, "  but out, over them, while the keys are on it")
        bar.keys.close()
        command.go(["rm", flag], () => ipc(["call", "nova.bar", "syncHidden"], () =>
          waiter.when(() => !bar.tucked && strip.margins.top === 0 && strip.exclusionMode === ExclusionMode.Auto, "and comes back", two)))
      })))
  }

  function two() {
    // Named by how many there were before it, in the tests before this one too.
    const second = () => Quickshell.screens.find(screen => screen.name !== "HEADLESS-1")?.name ?? ""
    command.go(["swaymsg", "create_output"], () => waiter.when(() => laid(second(), 8), "a second screen has its bar", () => {
      const other = second()
      same(row(other), row("HEADLESS-1"), "a second screen has the same bar")
      const shown = bar.slots.filter(slot => slot.widgetId === "disk").map(slot => slot.widget.said.text)
      same([shown, runs()], [["91%", "91%"], 1], "a user's command shows on both, and ran once")
      const on = screen => bar.slotsOf("one").find(slot => slot.screenName === screen).widget
      bar.focusedScreen = other
      bar.openPanel("one")
      check(on(other).opened && !on("HEADLESS-1").opened, "a panel opens on the focused screen")
      bar.focusedScreen = "HEADLESS-1"
      check(bar.panelOpen("one") && bar.closePanel("one") && !on(other).opened, "and closes wherever it is open")
      ipc(["call", "nova.clock", "refresh"], () => {
        same(bar.copiesOf("nova.clock").map(clock => clock.refreshed), [1, 1], "a new time zone reaches the clock on both")
        bar.focusedScreen = other
        bar.openPanel("one")
        command.go(["swaymsg", "output " + other + " unplug"], () =>
          waiter.when(() => bar.slots.every(slot => slot.screenName === "HEADLESS-1") && bar.copiesOf("a").length === 1, "and its bar goes with it", finish))
      })
    }))
  }

  function finish() {
    check(true, "unplugged, its bar goes with it")
    check(!bar.popup && bar.openPanel("one") && bar.popup === slot("one").widget, "  and a panel open there, which opens here again")
    console.log("DONE")
    Qt.quit()
  }
}
