// platform: wayland
import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/notifications" as Notifications

// The toasts as screens come and go: on each of them; and a screen that goes
// while the pointer is on its toasts, or a reply is written there, holds the
// others' for no longer, and the reply goes on where there is one.
ShellRoot {
  id: test

  Component { id: sent; SentNotification {} }
  Notifications.Service {
    id: service
    shell: QtObject {
      property var shellConfig: ({})
      property var bar: null
      function serviceFor(id) { return null }
    }
  }
  property var friend: null

  // The screen that comes and goes, and its window.
  property string second: ""
  function windowOn(name) {
    return Array.prototype.find.call(service.windows, window => window.screen && window.screen.name === name) || null
  }
  function all(item, test, found) {
    found = found || []
    for (const child of item.children) {
      if (test(child)) found.push(child)
      all(child, test, found)
    }
    return found
  }
  function card(window) {
    return window ? all(window.contentItem, item => item.swiped !== undefined && item.visible)[0] || null : null
  }
  function field(window) {
    return all(window.contentItem, item => item.placeholderText !== undefined)[0] || null
  }

  Process { id: sway }
  function plug() {
    sway.command = ["swaymsg", "-q", "create_output"]
    sway.running = true
  }
  function unplug() {
    sway.command = ["swaymsg", "-q", "output", second, "unplug"]
    sway.running = true
  }
  function plugged() {
    if (service.windows.length !== 2) return false
    second = Quickshell.screens[1].name
    // Drawn: until then its window has yet to be told its size, and what is
    // pointed at moves away.
    return !!card(windowOn(second)) && windowOn(second).framed
  }

  TestCase {
    id: input
    name: "input"
    when: false
  }

  Waiter {
    id: waiter
    seconds: 5
  }

  property var steps: [
    ["one comes up", () => friend = test.send("Robin", { hasInlineReply: true }), () => !!card(service.windows[0])],
    ["and on a screen that is plugged in", plug, plugged],
    ["under the pointer there, it is held", () => {
      input.parent = windowOn(second).contentItem
      input.mouseMove(card(windowOn(second)), 100, 20)
    }, () => service.still],
    ["  and no longer once the screen is gone", unplug, () => service.windows.length === 1 && !service.still],
    ["a reply is begun on a second screen", plug, plugged],
    ["  in its field", () => service.startReply(service.now[0].key, second), () => !!field(windowOn(second))],
    ["  and goes on here once that is gone", () => {
      field(windowOn(second)).text = "On my way"
      unplug()
    }, () => service.windows.length === 1 && field(service.windows[0])?.text === "On my way"],
    ["  and is sent, and nothing held", () => field(service.windows[0]).accepted(), () => friend.told === "On my way" && !service.still]
  ]
  function send(summary, changes) {
    const note = sent.createObject(test, Object.assign({ summary: summary }, changes))
    service.arrive(note)
    return note
  }
  function next() {
    const step = steps.shift()
    if (!step) {
      console.log("DONE")
      return Qt.quit()
    }
    step[1]()
    waiter.when(step[2], step[0], () => {
      console.log("ok   " + step[0])
      next()
    })
  }
  Component.onCompleted: Qt.callLater(next)
}
