import QtQuick
import QtTest
import Quickshell
import qs.Commons as Commons
import qs.Ui
import "lib"

// Every control of the shell's by the keyboard alone: Tab reaches each in
// turn, each has a name for a screen reader and shows its ring, and its own
// keys work it. The pointer's click gives the focus without the ring.
ShellRoot {
  id: test

  property int pressed: 0
  property bool on: false
  property string size: "b"
  property string font: "Mono"
  property real level: 0.5
  property string found: ""

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  TestCase { id: input; name: "input"; when: false }
  Waiter { id: waiter }

  FloatingWindow {
    id: window
    implicitWidth: 500
    implicitHeight: 700
    color: "black"

    FocusScope {
      id: page
      anchors.fill: parent
      focus: true

      Column {
        width: parent.width
        spacing: 10
        Button { id: button; text: "Restart"; tabStop: true; onClicked: test.pressed++ }
        PanelActionButton { id: action; iconText: "x"; tooltipText: "Forget network"; tabStop: true; onClicked: test.pressed += 10 }
        ListRow { id: row; label: "Trash"; clickable: true; onClicked: test.pressed += 100 }
        Toggle { id: toggle; label: "Night light"; checked: test.on; onClicked: test.on = !test.on }
        ToggleSwitch { id: alone; name: "Bluetooth"; onToggled: test.pressed += 1000 }
        ButtonGroup { id: group; name: "Size"; options: ["a", "b", "c"]; value: test.size; onChanged: value => test.size = value }
        Dropdown { id: dropdown; name: "Font"; options: ["Iosevka", "Mono", "Noto"]; value: test.font; onChanged: value => test.font = value }
        LevelSlider { id: slider; name: "Volume"; value: test.level; onLetGo: at => test.level = at }
        SearchField { id: search; onTextChanged: test.found = text }
      }
    }
  }

  function at() { return page.Window.activeFocusItem }
  function key(code) { input.keyClick(code) }

  // Whether a ring in the accent is drawn round or in <item>.
  function ringed(item) {
    if (item.visible && item.edgeState === "focus") return true
    if (item.visible && item.border?.width > 0 && Qt.colorEqual(item.border.color, Commons.Color.accent)) return true
    return Array.from(item.children).some(ringed)
  }

  Component.onCompleted: waiter.when(() => window.visible && page.activeFocus, "the window has the keys", walk)

  function walk() {
    const names = []
    for (let i = 0; i < 9; i++) {
      key(Qt.Key_Tab)
      names.push(at().Accessible.name)
      check(ringed(at()) || at() === search, names[i] + " shows its ring")
    }
    check(JSON.stringify(names) === JSON.stringify(["Restart", "Forget network", "Trash", "Night light", "Bluetooth", "Size", "Font: Mono", "Volume", "Search"]),
      "Tab reaches each control, by its name: " + names)
    use()
  }

  function use() {
    for (const item of [button, action, row, alone]) {
      item.forceActiveFocus()
      for (const code of [Qt.Key_Space, Qt.Key_Return, Qt.Key_Enter]) key(code)
    }
    check(pressed === 3333, "Space, Return and Enter click what can be clicked: " + pressed)
    toggle.forceActiveFocus()
    key(Qt.Key_Space)
    check(on && toggle.Accessible.checked, "Space turns a switch on, and a screen reader hears it")

    group.forceActiveFocus()
    key(Qt.Key_Right)
    check(size === "b", "an arrow walks a group of buttons, and chooses nothing")
    check(Array.from(group.children).filter(one => one.Accessible.focused).map(one => one.text).join() === "c", "and a screen reader is told where it is")
    key(Qt.Key_Return)
    check(size === "c", "Return takes the one walked to")

    for (const item of [button, row, alone]) {
      item.hasCursor = true
      check(item.Accessible.focused, "a panel's cursor on " + item.Accessible.name + " is the focus to a screen reader")
      item.hasCursor = false
    }

    slider.forceActiveFocus()
    key(Qt.Key_Right)
    check(Math.abs(level - 0.55) < 0.001, "an arrow moves a slider a step: " + level)
    key(Qt.Key_Home)
    check(level === 0, "Home takes it to its start")

    search.forceActiveFocus()
    key(Qt.Key_N)
    check(found === "n", "a letter goes to the search")
    key(Qt.Key_Escape)
    check(found === "" && search.activeFocus, "Escape clears it first")

    input.mouseClick(button)
    check(button.activeFocus && !ringed(button), "a click gives the focus, and no ring")

    dropdown.children[0].forceActiveFocus()
    key(Qt.Key_Return)
    waiter.when(() => at() !== dropdown.children[0] || test.font !== "Mono", "the list opens", () => {
      key(Qt.Key_I)
      key(Qt.Key_Return)
      check(font === "Iosevka", "a letter finds an option, and Return takes it: " + font)
      console.log("DONE")
      Qt.quit()
    })
  }
}
