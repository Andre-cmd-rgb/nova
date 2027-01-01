//@ pragma NativeTextRendering
import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import "plugins/greeter"

// The login screen as greeter.qml has it, and a person at its keyboard, whose
// every move is a word of $HANDS, one after the other:
//
//   shown           waits for the login screen to be there
//   type:<letters>  presses these keys
//   key:<name>      presses Return, Left, Right, Tab, Down, Escape...
//   click:<words>   clicks what has these words on it
//   chosen:<name>   waits for this person to be the one lit
//   failed:<words>  waits for a login refused in these words
//   still           waits for what moves to have come to rest
//   picture:<name>  takes one of the whole display, to $PICTURES/<name>.png
//
// What does not come within five seconds ends it with an error.
ShellRoot {
  id: root

  property var moves: Quickshell.env("HANDS").split(" ")
  property var wait: null
  property int left: 0

  Greeter { id: greeter }

  TestCase {
    id: hands
    name: "hands"
    when: false
  }

  function window() {
    return greeter.displays.instances[0] ?? null
  }

  function view() {
    const shown = window()
    return shown ? find(shown.contentItem, item => item.greeter !== undefined) : null
  }

  function find(item, matches) {
    if (!item || !item.visible) return null
    if (matches(item)) return item
    for (const child of item.children) {
      const found = find(child, matches)
      if (found) return found
    }
    return null
  }

  // What there is on the screen, for a failure to show.
  function tree(item, indent) {
    if (!item) return indent + "nothing"
    return indent + item + (item.visible ? "" : " hidden") + (item.text ? " '" + item.text + "'" : "") + "\n"
      + Array.from(item.children).map(child => tree(child, indent + "  ")).join("")
  }

  function waitFor(done) {
    wait = done
    left = 100
  }

  function move(word) {
    const at = word.indexOf(":")
    const verb = at < 0 ? word : word.slice(0, at)
    const rest = at < 0 ? "" : word.slice(at + 1).replace(/_/g, " ")
    switch (verb) {
    case "shown":
      return waitFor(() => {
        const there = view()
        if (!there || !find(there, item => item.framed === true)) return false
        hands.parent = there
        return true
      })
    case "type":
      for (const letter of rest) hands.keyClick(letter)
      return
    case "key": return hands.keyClick(Qt["Key_" + rest])
    case "click": {
      // An open list's rows are over the view, not in it.
      const words = find(hands.Window.window.contentItem, item => item.text === rest)
      if (!words) return say("FAIL nothing says " + rest)
      return hands.mouseClick(words, words.width / 2, words.height / 2)
    }
    case "chosen": return waitFor(() => !!find(hands.parent, item => item.name === rest && item.current === true))
    case "failed": return waitFor(() => !greeter.checking && greeter.failure === rest)
    case "still": {
      let frames = 10
      return waitFor(() => --frames < 0)
    }
    case "picture":
      grim.command = ["grim", Quickshell.env("PICTURES") + "/" + rest + ".png"]
      grim.running = true
      return waitFor(() => !grim.running)
    }
    say("FAIL no such move: " + word)
  }

  function say(words) {
    console.log("hands: " + words)
    if (!words.startsWith("FAIL")) return
    moves = []
    Qt.exit(3)
  }

  Process { id: grim }

  // One move at a time: pressing a key may run what is due meanwhile.
  Timer {
    id: turn
    interval: 50
    running: true
    onTriggered: {
      root.go()
      if (root.moves.length > 0) turn.restart()
      else letIn.start()
    }
  }

  // By the last move the person is in, and this is ended.
  Timer {
    id: letIn
    interval: 5000
    onTriggered: root.say("FAIL nobody was let in: " + greeter.failure)
  }

  function go() {
    const word = moves[0]
    if (!wait) {
      move(word)
    } else if (wait()) {
      wait = null
    } else if (--left <= 0) {
      say("FAIL waited in vain: " + word + "\n" + tree(window()?.contentItem, "  "))
    }
    if (wait || moves.length === 0) return
    moves.shift()
    say("did " + word.replace(/^type:.*/, "type"))
  }
}
