// platform: wayland
import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/notifications" as Notifications

// The toasts as drawn: in their corner, one below the other, none over
// another and nothing past a card's edge; an app's fanned out under the
// pointer; and the pointer's ways with them: a button, a reply, the cross, a
// right click and a swipe. Pictures of them go to /tmp/nova-shots, for a look.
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
    property real expireTimeout: 30000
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
    function sendInlineReply(text) {
      told = text
      closed(2)
    }
  }
  Component { id: fake; Fake {} }

  Notifications.Service {
    id: service
    shell: QtObject {
      property var shellConfig: ({})
      property var bar: null
      function serviceFor(id) { return null }
    }
  }

  readonly property string icons: "file://" + Quickshell.env("TEST_PLUGINS") + "/../../../icons/hicolor/scalable/apps/"
  property int ids: 0
  function send(summary, body, changes) {
    const note = fake.createObject(test, Object.assign({ id: ++ids, summary: summary, body: body }, changes))
    service.arrive(note)
    return note
  }

  readonly property var window: service.windows[0]
  function all(item, test, found) {
    found = found || []
    for (const child of item.children) {
      if (test(child)) found.push(child)
      all(child, test, found)
    }
    return found
  }
  function cards() {
    return all(window.contentItem, item => item.swiped !== undefined && item.visible)
  }
  function card(summary) {
    return cards().find(card => card.row.summary === summary) || null
  }
  function button(card, text) {
    return all(card, item => item.text === text && item.clicked !== undefined && item.visible)[0] || null
  }
  function drawn(card) {
    return all(card, item => item.sourceSize !== undefined && item.visible && item.status === Image.Ready).length
  }
  // A place in the window, { top, bottom, left, right }.
  function box(item) {
    const at = item.mapToItem(window.contentItem, 0, 0)
    return { left: at.x, top: at.y, right: at.x + item.width, bottom: at.y + item.height }
  }
  function settled() {
    const piles = all(window.contentItem, item => item.spread !== undefined)
    return piles.length === service.piles.length && piles.every(pile => pile.x === 0 && pile.opacity === 1)
  }

  TestCase {
    id: input
    name: "input"
    when: false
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

  function inOrder() {
    const boxes = cards().map(box).sort((a, b) => a.top - b.top)
    return boxes.length > 0 && boxes.every((one, at) => one.right <= window.width && one.left >= window.width - 400
      && one.top >= (at === 0 ? window.top : boxes[at - 1].bottom + 4) && one.bottom <= window.height)
  }
  function inside() {
    return cards().every(card => all(card, item => item.visible && item.opacity > 0 && item.width > 0 && item.text !== undefined && item.contentWidth !== undefined && !item.clicked)
      .every(words => {
        const outer = box(card), inner = box(words)
        return inner.left >= outer.left && inner.right <= outer.right + 0.5 && inner.top >= outer.top && inner.bottom <= outer.bottom + 0.5
      }))
  }

  // The field of a reply being written.
  function field() {
    return all(window.contentItem, item => item.placeholderText !== undefined)[0] || null
  }
  // How much of a toast is to be seen, from 0 to 1, in each frame of the window.
  property var seen: []
  function strength(item) {
    let all = 1
    for (; item; item = item.parent) all *= item.opacity
    return all
  }
  Connections {
    target: test.window ? test.window.contentItem.Window.window : null
    function onFrameSwapped() { if (test.cards().length > 0) test.seen.push(test.strength(test.cards()[0])) }
  }
  // And of one that goes, at each step of it.
  property var goer: null
  property var going: []
  Connections {
    target: test.goer
    function onOpacityChanged() { test.going.push(test.goer.opacity) }
  }

  // Whether the window was there still, a moment after its last toast left.
  property bool lingered: false

  property var friend: null
  property var steps: [
    ["the first toast comes in from the window's first frame on, and is not there at once",
      () => send("Copied", "", { appName: "Files", appIcon: icons + "nova-calculator.svg" }),
      () => seen[0] < 0.5 && seen[seen.length - 1] === 1],
    ["one that goes is mostly gone half way, before the next takes its place", () => {
      goer = all(window.contentItem, item => item.spread !== undefined)[0]
      service.dismissAll()
    }, () => {
      const steps = going.filter(strength => strength > 0 && strength < 1)
      return !window.visible && steps.length > 0 && steps.reduce((sum, strength) => sum + strength, 0) / steps.length < 0.5
    }],
    ["the toasts are in the corner, one below the other", () => {
      service.clear(service.now)
      send("Copied", "", { appName: "Files", appIcon: icons + "nova-calculator.svg" })
      send("Alex", "Lunch at one?")
      send("Alex", "Or <b>half past</b>, if that is <a href=\"https://example.com\">better</a> for you: the kitchen closes at two, and I would like to have a word about Friday before the others come back from their meeting in town.")
      friend = send("Robin", "Are you there?", { image: icons + "nova-app-store.svg", appIcon: icons + "nova-calculator.svg", hasInlineReply: true, inlineReplyPlaceholder: "Reply", actions: [{ identifier: "read", text: "Mark as Read" }] })
      send("holiday-pictures.zip", "3 minutes left", { appName: "Browser", hints: { value: 40 } })
      send("The disk is almost full", "1.2 GB left on /home.", { appName: "Disks", urgency: 2, actions: [{ identifier: "look", text: "Free Up Space" }] })
    }, () => cards().length === 4 && settled() && inOrder()],
    ["nothing is drawn past a card's edge", () => {}, inside],
    ["a picture is drawn with its app's icon on it, and an icon alone", () => {}, () => drawn(card("Robin")) === 2 && drawn(card("Copied")) === 1],
    ["a picture of them", () => shoot("toasts"), () => taken],

    ["under the pointer, an app's are fanned out, and none leaves", () => input.mouseMove(card("Robin"), 200, 20), () => cards().length === 6 && settled() && inOrder() && service.still],
    ["and nothing is past a card's edge", () => {}, inside],
    ["a picture of them", () => shoot("toasts-under-the-pointer"), () => taken],
    ["the cross sends one to the list", () => input.mouseClick(all(card("Robin"), item => item.iconText !== undefined && item.visible)[0]), () => !card("Robin") && service.rows.length === 6],

    ["a button to reply opens a field", () => {
      service.raise(service.rows.find(row => row.summary === "Robin").key)
    }, () => card("Robin") && settled()],
    ["  in its place", () => input.mouseClick(button(card("Robin"), "Reply")), () => all(card("Robin"), item => item.placeholderText !== undefined).length === 1],
    ["a picture of it", () => shoot("toasts-reply"), () => taken],
    ["  and the pointer meets no window below, which would take the keyboard", () => {}, () => window.mask.width === window.width && window.mask.height === window.height],
    ["a click beside the toasts ends it", () => {
      field().text = "On my"
      input.mouseClick(window.contentItem, 100, 600)
    }, () => service.replying === "" && window.mask.height < window.height],
    ["  and what was written is there as it is taken up again", () => input.mouseClick(button(card("Robin"), "Reply")), () => field().text === "On my"],
    ["  and sent", () => {
      field().text += " way"
      field().accepted()
    }, () => friend.told === "On my way" && !service.rows.some(row => row.summary === "Robin")],

    ["a small move of the pointer moves nothing away", () => input.mouseDrag(card("holiday-pictures.zip"), 100, 20, 30, 0, Qt.LeftButton, Qt.NoModifier, 20), () => card("holiday-pictures.zip").swiped === 0],
    ["a swipe sends one to the list", () => input.mouseDrag(card("holiday-pictures.zip"), 20, 20, 250, 0, Qt.LeftButton, Qt.NoModifier, 20), () => !card("holiday-pictures.zip")],
    ["a right click does", () => input.mouseClick(card("Copied"), 100, 10, Qt.RightButton), () => !card("Copied")],
    ["the last one is seen out, and the window goes", () => {
      service.dismissAll()
      Qt.callLater(() => Qt.callLater(() => lingered = window.visible))
    }, () => lingered && !window.visible],

    ["the pointer on the lower of two", () => {
      service.clear(service.now)
      send("Sam", "Are you there?")
      send("backup.zip", "Done", { appName: "Files" })
    }, () => cards().length === 2 && settled()],
    ["  holds both", () => input.mouseMove(card("Sam"), 200, 20), () => service.still],
    ["  and that one gone by its cross, not the other, though the pointer has not moved", () => input.mouseClick(all(card("Sam"), item => item.iconText !== undefined && item.visible)[0]),
      () => cards().length === 1 && settled() && !service.still]
  ]
  function next() {
    const step = steps.shift()
    if (!step) {
      console.log("DONE")
      return Qt.quit()
    }
    if (input.parent !== window.contentItem) input.parent = window.contentItem
    step[1]()
    waiter.when(step[2], step[0], () => {
      console.log("ok   " + step[0])
      next()
    })
  }
  Component.onCompleted: Qt.callLater(next)
}
