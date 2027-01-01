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
//   failed          waits for a login refused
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
    for (const child of greeter.children)
      if (child && child.instances !== undefined) return child.instances[0]
    return null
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
        if (!there || !find(there, item => item.revealed === true && item.shown === 1)) return false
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
    case "failed": return waitFor(() => !greeter.checking && greeter.failure !== "")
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
    if (words.startsWith("FAIL")) Qt.exit(3)
  }

  Process { id: grim }

  Timer {
    interval: 50
    running: true
    repeat: true
    onTriggered: {
      if (root.wait) {
        if (!root.wait()) {
          if (--root.left <= 0) root.say("FAIL waited in vain: " + root.moves[0] + "\n" + root.tree(root.window()?.contentItem, "  "))
          return
        }
        root.wait = null
      } else if (root.moves.length > 0) {
        root.move(root.moves[0])
        if (root.wait) return
      } else return
      root.say("did " + root.moves.shift())
    }
  }
}
