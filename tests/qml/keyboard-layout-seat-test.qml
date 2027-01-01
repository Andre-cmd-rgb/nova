// stub: bin/hyprctl hyprctl
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/bar/widgets" as Widgets

// The keyboard's layout, the real widget and its service on a fake bar, with
// Hyprland's answer a file: which keyboard counts among the buttons and the
// virtual ones Hyprland lists, the code shown, and a click that switches
// them all.
ShellRoot {
  id: test

  property Item stage: Item {}
  property Widgets.KeyboardLayoutSeat service: Widgets.KeyboardLayoutSeat {}
  readonly property var services: ({ "nova.keyboard-layout": service })

  property QtObject fakeBar: QtObject {
    readonly property int thickness: 30
    readonly property string fontFamily: "monospace"
    readonly property color textColour: "white"
    readonly property color urgent: "red"
    readonly property bool textFades: false
    property QtObject tip: QtObject {
      function ask(button, text) {}
      function withdraw(button) {}
    }
    property var shell: ({ serviceFor: id => test.services[id] ?? null })
    function listButton(button, on) {}
  }

  Waiter {
    id: waiter
    seconds: 8
  }

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    console.log((ok ? "ok   " : "FAIL ") + what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  function keyboard(name, layout, index, keymap) {
    return { name: name, layout: layout, active_layout_index: index, active_keymap: keymap }
  }

  // What the service makes of these keyboards.
  function of(keyboards, named) {
    service.named = named || ""
    service.take(JSON.stringify({ keyboards: keyboards }))
    return [service.several, service.code, service.keymap]
  }

  // The calls the stub saw, but Style's reads of Hyprland's look.
  function calls() {
    callsFile.reload()
    return callsFile.text().split("\n").filter(line => line !== "" && !line.includes(" getoption "))
  }

  FileView {
    id: callsFile
    path: Quickshell.env("HOME") + "/stub-calls"
    blockAllReads: true
    printErrors: false
  }

  FileView {
    id: devices
    path: Quickshell.env("HOME") + "/devices.json"
    blockWrites: true
    printErrors: false
  }

  Component { id: layout; Widgets.KeyboardLayout {} }

  Component.onCompleted: {
    devices.setText(JSON.stringify({ keyboards: [keyboard("power-button", "us,de", 0, "English (US)"), keyboard("laptop", "us,de", 1, "German")] }))
    Qt.callLater(begin)
  }

  function begin() {
    same(calls(), [], "with no bar to show it, nothing is asked")
    const copies = [layout.createObject(stage, { bar: fakeBar }), layout.createObject(stage, { bar: fakeBar })]
    waiter.when(() => service.keyboard !== null, "Hyprland is asked", () => {
      same([copies.map(copy => copy.visible), service.code, service.keymap, calls()], [[true, true], "DE", "German", ["hyprctl -j devices"]],
        "two screens show the layout of the keyboard typed on, asked for once")
      service.next()
      waiter.when(() => calls().length === 2, "a click switches", () => {
        same(calls()[1], "hyprctl switchxkblayout all 0", "a click goes on to the next layout, after the last the first, on every keyboard")
        rules()
      })
    })
  }

  function rules() {
    const button = keyboard("power-button", "us,de", 0, "English (US)")
    same(of([button, keyboard("laptop", "us,de", 0, "English (US)")]), [true, "US", "English (US)"], "none switched yet")
    same(of([button, keyboard("usb", "us,de", 1, "German"), keyboard("laptop", "us,de", 0, "English (US)")], "laptop"), [true, "US", "English (US)"],
      "the one that switched last counts")
    same(of([keyboard("hl-virtual-keyboard-fcitx", "us,de", 1, "German"), button], "gone"), [true, "US", "English (US)"], "a virtual keyboard never, and one unplugged no more")
    same([0, 1, 2].map(at => of([keyboard("laptop", "us,de,us", at, "English (US)")])[1]), ["US1", "DE", "US2"], "two of one code are told apart")
    same(of([keyboard("laptop", "us", 0, "English (US)")]), [false, "US", "English (US)"], "a keyboard with one layout shows nothing")
    same(of([]), [false, "", ""], "nor does a computer with no keyboard")
    service.take("couldn't connect")
    same(service.keyboard, null, "an answer that is none changes nothing")
    finish()
  }
}
