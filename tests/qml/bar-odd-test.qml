// platform: wayland
// warns: HYPRLAND_INSTANCE_SIGNATURE
import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui
import "lib"
import "plugins/bar" as Parts
import "plugins/bar/widgets" as Widgets

// The real bar with widgets that are not as they should be, and the pointer
// where nothing is drawn: a width that is none, a setting of the wrong kind,
// a user's widget over a save of shell.json; the corners of the screen, the
// room between workspaces, a press on the bar with a card open, and a
// screen with a background of its own.
ShellRoot {
  id: test

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    check(ok, what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  Waiter { id: waiter }

  TestCase {
    id: input
    name: "input"
    when: false
  }

  // ------------------------------------------------------- the widgets

  component Block: BarWidget {
    id: block
    property var heard: []
    implicitWidth: 60
    implicitHeight: thickness

    BarButton {
      anchors.fill: parent
      bar: block.bar
      text: block.widgetId
      tip: block.setting("tip", "")
      onClicked: which => block.heard = block.heard.concat([which])
      onScrolled: delta => block.heard = block.heard.concat([delta])
    }
  }

  component Card: Block {
    id: card
    property bool opened: false
    function open() { bar.claimPopup(card, true); opened = true }
    function close() { bar.claimPopup(card, false); opened = false }
  }

  Component { id: blocks; Block {} }
  Component { id: cards; Card {} }
  Component { id: nowhere; Block { implicitWidth: NaN } }
  Component { id: title; Widgets.ActiveWindow { window: ({ title: "Notes\n\non  two lines", appId: "notes" }) } }
  Component { id: workspaces; Widgets.Workspaces { hyprland: test.hyprland } }

  property var asked: []
  readonly property var hyprland: ({
    monitors: { values: [] }, focusedWorkspace: { id: 2 }, workspaces: { values: [] },
    dispatch: words => { asked = asked.concat([words.replace(/\D/g, "")]) }
  })

  function config() {
    return {
      layout: {
        left: [{ id: "first", tip: "The first" }, { id: "nowhere" }, { id: "nova.workspaces" }, { id: "nova.active-window", maxWidth: "400px" }],
        center: [{ id: "mine", source: own.path }],
        right: [{ id: "card" }, { id: "last" }]
      }
    }
  }

  Parts.Bar {
    id: bar
    focusedScreen: ""
    widgets: ({
      first: { component: blocks }, last: { component: blocks }, card: { component: cards }, nowhere: { component: nowhere },
      "nova.workspaces": { component: workspaces }, "nova.active-window": { component: title }
    })
  }

  FileView {
    id: own
    path: Quickshell.env("HOME") + "/own.qml"
    printErrors: false
    onSaved: {
      bar.config = test.config()
      waiter.when(() => widget("last")?.width === 60 && widget("mine")?.width === 40, "the bar is up", test.widths)
    }
  }

  function widget(id) {
    return bar.copiesOf(id)[0] ?? null
  }

  readonly property Item sections: bar.slots[0]?.sections ?? null

  // --------------------------------------------------------- the steps

  Component.onCompleted: own.setText("import QtQuick\nItem { implicitWidth: 40; implicitHeight: 20 }\n")

  function widths() {
    same([widget("nowhere").width, widget("first").width], [0, 60], "a widget whose width is none has no room, and the others theirs")
    const words = widget("nova.active-window")
    check(words.title === "Notes on two lines" && words.width > 100, "a title's width that is no number is Nova's own, and its words are on one line")
    const kept = widget("mine")
    bar.config = config()
    waiter.stays(() => widget("mine") === kept, "a user's widget is kept as shell.json is saved", corners)
  }

  function corners() {
    const first = widget("first"), last = widget("last")
    const right = sections.width - 1
    input.mouseClick(sections, 0, 0)
    input.mouseClick(sections, right, 0, Qt.RightButton)
    input.mouseWheel(sections, right, 0, 0, 120)
    same([first.heard, last.heard], [[Qt.LeftButton], [Qt.RightButton, 120]], "a click or the wheel in a corner of the screen is the widget's there")

    const row = widget("nova.workspaces")
    const spots = Math.floor(row.children[0].width)
    for (let x = 0; x < spots; x++) input.mouseClick(row, x, 2)
    same([asked.length, Array.from(new Set(asked))], [spots, ["1", "2", "3", "4", "5"]], "a click between two workspaces goes to one of them")
    const empty = row.children[0].children.find(button => button.text === "3")
    const paper = Qt.color("#faf4ed"), ink = Qt.color("#575279")
    check(Util.contrast(Qt.tint(paper, Qt.alpha(ink, empty.opacity)), paper) >= 3, "the number of one with no windows is faint, and is seen in Rosé Pine too")
    names()
  }

  function names() {
    const button = id => widget(id).children.find(child => child.pressable !== undefined)
    same([button("first"), button("last")].map(at => [at.Accessible.role, at.Accessible.name]),
      [[Accessible.Button, "The first"], [Accessible.Button, "last"]], "a screen reader says what a button is by its tooltip, or its words")
    cardOpen()
  }

  function cardOpen() {
    const card = widget("card")
    card.open()
    input.mouseClick(card, 30, 10)
    check(card.opened, "a click on a widget leaves its own card to it")
    input.mouseClick(sections, sections.width - 200, 10)
    check(!card.opened && bar.popup === null, "a press on the bar where there is nothing closes the card")
    card.open()
    input.mouseClick(widget("last"), 30, 10)
    check(!card.opened, "  and one on another widget")
    backgrounds()
  }

  function backgrounds() {
    const size = Quickshell.screens[0].width + "x" + Quickshell.screens[0].height
    same(bar.seeThrough.screens, [size], "a see-through bar is read over the background in use")
    bar.shell = { serviceFor: id => id === "nova.background" ? { keyOf: screen => screen.name, own: { [Quickshell.screens[0].name]: "/lake.jpg" } } : null }
    same(bar.seeThrough.screens, [size + "=/lake.jpg"], "  and over a screen's own where it has one")
    console.log("DONE")
    Qt.quit()
  }
}
