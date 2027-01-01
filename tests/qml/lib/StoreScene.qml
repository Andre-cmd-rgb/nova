import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import qs.Commons as Commons

// What the App Center's tests share: its window's controls by their words,
// keys and clicks, the calls stubs/apps noted, pictures for CI to keep, and
// steps one after the other, each a wait for what it checks; with a fourth
// word, a check that it stays so for a while:
//
//   play([["the window opens", () => store.visible, () => store.close()], picture("front")])
Item {
  id: scene

  required property var store
  readonly property string home: Quickshell.env("HOME")
  property var steps: []
  property string kept: ""

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function play(list) {
    steps = [].concat(...list.map(step => typeof step[0] === "string" ? [step] : step))
    next()
  }

  function next() {
    if (steps.length === 0) {
      console.log("DONE")
      Qt.quit()
      return
    }
    const [what, ready, then, stays] = steps[0]
    steps = steps.slice(1)
    waiter[stays ? "stays" : "when"](ready, what, () => {
      if (what !== "" && !stays) check(true, what)
      if (then) then()
      next()
    })
  }

  Waiter {
    id: waiter
    seconds: 6
  }

  // ---- what the window shows ----------------------------------------------------

  function window() {
    for (var i = 0; i < store.data.length; i++)
      if (store.data[i] && store.data[i].contentItem !== undefined) return store.data[i]
    return null
  }

  function shown(item) {
    for (var i = item; i; i = i.parent)
      if (!i.visible) return false
    return true
  }

  // Every item in the window that is seen and that <ok> says is one.
  function all(ok) {
    var found = []
    var walk = item => {
      if (!item.visible) return
      if (ok(item)) found.push(item)
      for (var i = 0; i < item.children.length; i++) walk(item.children[i])
    }
    walk(window().contentItem)
    return found
  }

  function says(words) {
    return all(item => item.text === words).length > 0
  }

  function button(words) {
    return all(item => item.text === words && item.clicked !== undefined)[0] || null
  }

  function press(words) {
    button(words).clicked()
  }

  // The apps listed, in tiles and rows; and in large cards.
  function listed() {
    return all(item => item.app !== undefined && (item.hasCursor !== undefined || item.line !== undefined)).map(item => item.app.name)
  }
  function cards() {
    return all(item => item.app !== undefined && item.file !== undefined).map(item => item.app.name)
  }

  // ---- what is done to it ---------------------------------------------------------

  function key(name, modifiers) {
    if (input.parent !== window().contentItem) input.parent = window().contentItem
    input.keyClick(name, modifiers)
  }

  TestCase {
    id: input
    name: "input"
    when: false
  }

  // ---- what its helpers were asked ------------------------------------------------

  FileView {
    id: calls
    path: scene.home + "/stub-calls"
    printErrors: false
    blockAllReads: true
  }

  function called(line) {
    calls.reload()
    return calls.text().split("\n").indexOf(line) >= 0
  }

  // Runs <script> with $HOME and $XDG_RUNTIME_DIR; a step waits for
  // `scene.ran`.
  property bool ran: false
  function sh(script) {
    ran = false
    shell.command = ["sh", "-c", script]
    shell.running = true
  }
  Process {
    id: shell
    onExited: scene.ran = true
  }

  // ---- pictures -----------------------------------------------------------------------

  // Once nothing loads or fades any more.
  function still() {
    return all(item => item.sourceSize !== undefined && item.status === Image.Loading).length === 0
      && all(item => item.opacity < 1 && item.opacity > 0 && (item.sourceSize !== undefined || item.store !== undefined)).length === 0
  }

  function picture(name) {
    return [["", still, () => keep(name)], ["", () => kept === name, null]]
  }

  function keep(name) {
    var target = window().contentItem.children[0]
    if (backing.parent !== target) backing.parent = target
    target.grabToImage(result => {
      result.saveToFile("/tmp/nova-shots/store/" + name + ".png")
      kept = name
    })
  }

  Rectangle {
    id: backing
    parent: null
    anchors.fill: parent
    z: -1
    color: Commons.Color.background
  }

  Component.onCompleted: sh("mkdir -p /tmp/nova-shots/store")
}
