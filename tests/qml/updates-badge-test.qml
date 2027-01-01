import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/bar/widgets" as Widgets

// The bar's count of updates, the real widget and its service on a fake bar,
// with `nova update check`'s answer written as it writes it, beside and then
// moved into place: the count is there only while updates wait, and follows
// the file with nobody telling.
ShellRoot {
  id: test

  property Item stage: Item {}
  property Widgets.SystemUpdateCheck service: Widgets.SystemUpdateCheck {}
  readonly property var services: ({ "nova.system-update": service })
  property var copies: []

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
    property string ran: ""
    function run(command) { ran = command }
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

  Process {
    id: writer
    command: ["sh", "-c", 'mkdir -p "$HOME/.local/state/nova" && cd "$HOME/.local/state/nova" && printf %s "$1" >updates.json.new && mv updates.json.new updates.json', "sh", ""]
  }

  function update(kind) {
    return { name: kind, old: "1", new: "2", size: 1, repo: "extra", kind: kind }
  }

  // [the answer, the count, the tooltip, what is checked]
  readonly property var steps: [
    [{ updates: [update("system")], restart: false }, 1, "1 update", "an update: a one"],
    [{ updates: [update("nova"), update("app"), update("flatpak")], restart: true }, 3, "A new Nova and 2 updates, with a restart", "a new Nova and more"],
    [{ updates: [update("nova")], restart: false }, 1, "A new Nova", "a new Nova alone"],
    [{ updates: [], restart: false }, 0, "", "up to date: nothing on the bar"],
    [{ updates: [update("aur"), update("system")], restart: false, error: "No network." }, 2, "2 updates", "no answer now, and what was known before"]
  ]
  property int step: 0

  Component { id: badge; Widgets.SystemUpdate {} }

  Component.onCompleted: Qt.callLater(begin)

  // The folder first: a file is followed in one that is there.
  function begin() {
    copies = [badge.createObject(stage, { bar: fakeBar }), badge.createObject(stage, { bar: fakeBar })]
    same([service.count, copies.map(copy => copy.visible)], [0, [false, false]], "never looked: nothing on the bar")
    for (const copy of copies) copy.destroy()
    copies = []
    writer.exited.connect(written)
    write()
  }

  function write() {
    writer.command = writer.command.slice(0, 4).concat([JSON.stringify(steps[step][0])])
    writer.running = true
  }

  function written() {
    if (copies.length === 0) copies = [badge.createObject(stage, { bar: fakeBar }), badge.createObject(stage, { bar: fakeBar })]
    const [answer, count, words, what] = steps[step]
    waiter.when(() => service.words === words && service.count === count, what, () => {
      same(copies.map(copy => copy.visible), [count > 0, count > 0], what)
      if (++step < steps.length) return Qt.callLater(write)
      const button = copies[0].children.find(child => child.click !== undefined)
      button.click(Qt.LeftButton)
      same([button.tip, button.Accessible.name, fakeBar.ran], ["2 updates", "2 updates", "nova-settings updates"], "a click opens Settings' Software Update")
      service.read("{ half an ans")
      same(service.count, 0, "a file that is no answer counts none")
      finish()
    })
  }
}
