// platform: wayland
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/notifications" as Notifications

// The list of notifications: where it opens, and all of it from the
// keyboard. Pictures of it go to /tmp/nova-shots, for a look.
ShellRoot {
  id: test

  component Fake: QtObject {
    property int id: 0
    property string appName: "Chat"
    property string desktopEntry: ""
    property string appIcon: ""
    property string image: ""
    property string summary: ""
    property string body: ""
    property int urgency: 1
    property real expireTimeout: -1
    property var hints: ({})
    property var actions: []
    property bool resident: false
    property bool hasInlineReply: false
    property string inlineReplyPlaceholder: ""
    property bool tracked: false
    property string told: ""
    signal closed(int reason)
    function expire() { closed(1) }
    function dismiss() { closed(2) }
  }
  Component { id: fake; Fake {} }

  // A bar with one thing on it, as far as a panel asks of one.
  PanelWindow {
    id: strip
    anchors { top: true; left: true; right: true }
    implicitHeight: 28
    Item { id: thing; property string screenName: strip.screen.name; x: 20; width: 20; height: 28 }
  }
  property Item bar: Item {
    readonly property int thickness: 28
    readonly property bool tucked: false
    readonly property string fontFamily: "monospace"
    readonly property color textColour: "white"
    readonly property string focusedScreen: ""
    readonly property var slots: [thing]
    readonly property var buttons: []
    property var popup: null
    function slotsOf(id) { return [] }
    function inWindow(item, window) { return window === strip }
    function claimPopup(key, open) { popup = open ? key : null }
  }

  Notifications.Service {
    id: service
    shell: QtObject {
      property var shellConfig: ({})
      property var bar: test.bar
      function serviceFor(id) { return null }
    }
  }

  property int ids: 0
  function send(summary, body, changes) {
    const note = fake.createObject(test, Object.assign({ id: ++ids, summary: summary, body: body }, changes))
    service.arrive(note)
    return note
  }

  readonly property var list: service.list
  function on() {
    return service.at(list.cursor)?.summary ?? list.cursor
  }
  function all(item, test, found) {
    found = found || []
    for (const child of item.children) {
      if (test(child)) found.push(child)
      all(child, test, found)
    }
    return found
  }
  function card() {
    return all(list.contentItem, item => item.contentFades !== undefined)[0]
  }

  // As PanelKeys hands them on: the headless compositor has no keyboard, and
  // gives no window the focus.
  function keys(...pressed) {
    const does = {
      up: () => list.keys.stepped(0, -1),
      down: () => list.keys.stepped(0, 1),
      left: () => list.keys.stepped(-1, 0),
      right: () => list.keys.stepped(1, 0),
      enter: () => list.keys.activated(Qt.Key_Return),
      x: () => list.keys.erased(),
      tab: () => list.keys.panel.switchPanel(1),
      escape: () => list.keys.panel.close()
    }
    for (const key of pressed) does[key]()
  }

  property bool taken: false
  Process {
    id: camera
    onExited: test.taken = true
  }
  function shoot(name) {
    taken = false
    camera.command = ["sh", "-c", "mkdir -p /tmp/nova-shots/notifications && grim \"/tmp/nova-shots/notifications/$1.png\"", "sh", name]
    camera.running = true
  }

  Waiter {
    id: waiter
    seconds: 5
  }

  property var friend: null
  property var mail: null
  property var steps: [
    ["it opens over the toasts, which it takes in", () => {
      send("Copied", "", { appName: "Files", appIcon: "folder" })
      send("Alex", "Lunch at one?")
      send("Alex", "Or <b>half past</b>, if that is better for you: the kitchen closes at two, and I would like to have a word about Friday before the others come back from their meeting in town.")
      send("holiday-pictures.zip", "3 minutes left", { appName: "Browser", hints: { value: 40 } })
      friend = send("Robin", "Are you there?", { hasInlineReply: true, inlineReplyPlaceholder: "Reply", actions: [{ identifier: "read", text: "Mark as Read", invoke: () => { friend.told = "read"; friend.closed(2) } }] })
      service.showHistory()
    }, () => service.listing && service.piles.length === 0 && service.unread === 0 && card().opacity === 1 && bar.popup !== null],
    ["at the end of the bar, a gap below it, as wide as the toasts", () => {}, () => {
      const at = card()
      return at.x + at.width === strip.width - 5 && at.y === strip.height + 5 && at.width === 380
    }],
    ["on the newest", () => {}, () => on() === "Robin"],
    ["a picture of it", () => shoot("list"), () => taken],
    ["Down goes along it, to the app's others and then the next app's", () => keys("down", "down", "down"), () => on() === "holiday-pictures.zip"],
    ["x clears one, and the next takes its place", () => keys("x"), () => service.rows.length === 4 && on() === "Copied"],
    ["Up and Right get to a button", () => keys("up", "up", "up", "right", "right"), () => on() === "Robin" && list.button === 1],
    ["  and Return presses it", () => keys("enter"), () => friend.told === "read" && service.rows.length === 3 && on() === "Alex"],
    ["one that comes meanwhile is in it, and no toast", () => send("Sam", "", {}), () => service.rows.length === 4 && service.piles.length === 0 && service.unread === 0],
    ["Tab goes to the switch, which Return turns", () => keys("tab", "enter"), () => on() === "switch" && service.doNotDisturb],
    ["beside it, all are cleared at once", () => keys("left", "enter"), () => service.rows.length === 0 && on() === "switch"],
    ["a picture of it empty", () => shoot("list-empty"), () => taken],
    ["Escape closes it, and nothing of it stays", () => keys("escape"), () => list === null && bar.popup === null],
    ["open again, with a mail in it", () => {
      mail = send("A mail", "", { actions: [{ identifier: "default", text: "Open", invoke: () => { mail.told = "open"; mail.closed(2) } }] })
      service.showHistory()
    }, () => service.listing && on() === "A mail"],
    ["Return opens the mail, which has the keyboard then", () => keys("enter"), () => mail.told === "open" && list === null && bar.popup === null],
    ["and with a button of Nova's own", () => {
      send("A snapshot", "")
      service.set(service.now[0].key, { answers: [{ says: "Restore now", argv: ["true"], main: false }] })
      service.showHistory()
    }, () => service.listing && on() === "A snapshot"],
    ["what it starts has it too", () => keys("right", "enter"), () => service.rows.length === 0 && list === null && bar.popup === null]
  ]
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
  Component.onCompleted: waiter.when(() => strip.width > 0, "the bar is there", next)
}
