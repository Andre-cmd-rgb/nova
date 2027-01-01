// platform: wayland
// warns: HYPRLAND_INSTANCE_SIGNATURE
import QtQuick
import QtTest
import Quickshell
import Quickshell.Wayland
import qs.Ui
import "lib"
import "plugins/bar" as Parts

// What is pressed while a panel of the bar opens is for that panel, and never
// for the window below. Hyprland keeps it from the panel's key on, and is asked
// for it once the panel has the keyboard. And a panel that opens in another's
// place has the other keep the keyboard until then, and pass on what it hears.
ShellRoot {
  id: test

  property var told: []
  property string holder: ""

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

  component Paned: Panel {
    id: paned
    property var heard: []
    readonly property alias card: card
    implicitWidth: 60
    implicitHeight: thickness

    PanelSurface {
      id: card
      host: paned
      widget: paned
      keys: hands
      wantHeight: 100
      hyprland: ({ dispatch: what => { test.told = test.told.concat(paned.widgetId + " " + what) } })
      // No keyboard here to be given: the test says who has it.
      hasKeys: test.holder === paned.widgetId

      PanelKeys {
        id: hands
        anchors.fill: parent
        panel: paned
        onStepped: (dx, dy) => paned.heard = paned.heard.concat([[dx, dy]])
        onActivated: paned.heard = paned.heard.concat(["Return"])
      }
    }
  }

  Component { id: panes; Paned {} }

  Parts.Bar {
    id: bar
    focusedScreen: "HEADLESS-1"
    widgets: ({ one: { component: panes }, two: { component: panes }, three: { component: panes } })
    config: ({ layout: { left: [], center: [], right: [{ id: "one" }, { id: "two" }, { id: "three" }] } })
  }

  function panel(id) { return bar.copiesOf(id)[0] }
  function asks(id) { return panel(id).card.visible && panel(id).card.WlrLayershell.keyboardFocus !== WlrKeyboardFocus.None }
  function press(id, ...keys) {
    input.parent = panel(id).card.contentItem
    keys.forEach(key => input.keyClick(key))
  }

  Component.onCompleted: waiter.when(() => ["one", "two", "three"].every(id => panel(id)?.width > 0), "the bar is up", opens)

  function opens() {
    bar.openPanel("one")
    waiter.when(() => panel("one").card.backingWindowVisible && panel("one").card.keys.activeFocus, "a panel opens", () => {
      same(told, [], "a panel without the keyboard yet asks Hyprland for nothing")
      holder = "one"
      same(told, ["one nova.give_keys"], "and for what was pressed since its key, once it has it")
      press("one", Qt.Key_Down)
      same(panel("one").heard, [[0, 1]], "  which goes into the panel")
      next()
    })
  }

  function next() {
    press("one", Qt.Key_Tab)
    same(["one", "two"].map(id => panel(id).opened), [false, true], "Tab opens the next one in its place")
    check(asks("one"), "  and the first keeps the keyboard until that one has it")
    press("one", Qt.Key_Down, Qt.Key_Return, Qt.Key_Tab, Qt.Key_Up)
    same(["one", "two", "three"].map(id => panel(id).heard), [[[0, 1]], [[0, 1], "Return"], [[0, -1]]],
      "  and passes on what it hears, to the one after that too")
    waiter.when(() => panel("three").card.backingWindowVisible, "the last is there", () => {
      check(asks("one"), "  on screen, and without the keyboard yet, it has the first wait")
      holder = "three"
      check(!asks("one") && !asks("two") && asks("three"), "once it has the keyboard, no other holds on to it")
      waiter.when(() => !panel("one").card.visible && !panel("two").card.visible, "the others are gone", () => {
        press("three", Qt.Key_Escape)
        check(!asks("three") && bar.popup === null, "and Escape gives the window below the keyboard at once")
        late()
      })
    })
  }

  // One that never gets the keyboard, as on a screen that went.
  function late() {
    bar.openPanel("one")
    holder = "one"
    bar.openPanel("two")
    check(asks("one"), "a panel waits for the one in its place")
    waiter.when(() => !asks("one"), "but not for long", () => {
      check(bar.panelOpen("two"), "but not for long, should that one not get the keyboard")
      console.log("DONE")
      Qt.quit()
    })
  }
}
