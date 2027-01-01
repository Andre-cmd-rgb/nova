// platform: wayland
import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/notifications" as Notifications

// Where a notification is: its toast, piled by app and timed; the list,
// where its buttons still work; gone once answered, cleared or closed by its
// sender. And what holds toasts back, a flood, and a shell that restarts. The
// notifications are stand-ins for Quickshell's; notifications-bus-test.qml
// has the real ones.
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
    function end(how) {
      told += how
      closed(2)
    }
    function expire() { end("expired") }
    function dismiss() { end("dismissed") }
    function sendInlineReply(text) { end(text) }
  }

  Component { id: fake; Fake {} }
  Component { id: maker; Notifications.Service { shell: test.shell } }
  property QtObject shell: QtObject {
    property var shellConfig: ({})
    property var bar: null
    function serviceFor(id) { return null }
  }
  property Item stage: Item {}
  property var service: null
  property int ids: 0

  function send(summary, changes) {
    const note = fake.createObject(stage, Object.assign({ id: ++ids, summary: summary }, changes))
    service.arrive(note)
    return note
  }

  function said(rows) {
    return rows.map(row => row.summary).join(" ")
  }
  function up() {
    return service.piles.map(pile => said(pile.rows)).join(", ")
  }
  function row(summary) {
    return service.now.find(row => row.summary === summary)
  }
  // The time of the toast saying <summary> is up.
  function runOut(summary) {
    service.ends[row(summary).key].at = Date.now()
    service.aim()
  }

  FileView {
    id: file
    path: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/notifications/rows.json"
    blockAllReads: true
    printErrors: false
  }
  function kept() {
    file.reload()
    return file.text()
  }

  // The pointer at <x>, <y> of the first screen's window.
  TestCase {
    id: input
    name: "input"
    when: false
  }
  function pointAt(x, y) {
    input.parent = service.windows[0].contentItem
    input.mouseMove(input.parent, x, y)
  }

  Waiter { id: waiter }

  // Each step: what it shows, what it does, and what then holds.
  property var steps: []
  function next() {
    const step = steps.shift()
    if (!step) {
      console.log("DONE")
      return Qt.quit()
    }
    step[1]()
    if (step[3] === "stays") return waiter.stays(step[2], step[0], next)
    waiter.when(step[2], step[0], () => {
      console.log("ok   " + step[0])
      next()
    })
  }

  property var one: null
  property var two: null
  property real moment: 0
  property bool sound: false

  Component.onCompleted: Qt.callLater(() => {
    service = maker.createObject(stage)
    steps = [
      ["a notification comes up, and counts as not seen", () => one = send("one", { actions: [{ identifier: "default", text: "", invoke: () => one.end("opened") }] }),
        () => up() === "one" && service.unread === 1 && !service.waiting && one.tracked],
      ["a second from the app is on top of its pile", () => two = send("two", {}), () => up() === "two one" && service.windows.every(window => window.visible)],
      ["its time up, it goes to the list, its sender none the wiser", () => runOut("one"), () => up() === "two" && said(service.rows) === "two one" && service.waiting && one.told === ""],
      ["under the pointer, none leaves", () => {
        pointAt(service.windows[0].width - 100, service.windows[0].top + 20)
        service.ends[row("two").key].at = Date.now() + 20
        service.aim()
      }, () => up() === "two", "stays"],
      ["and once it is off them, the time each had left runs", () => {
        pointAt(20, 600)
        moment = service.ends[row("two").key].at
      }, () => up() === "" && Date.now() >= moment],
      ["a click in the list still opens it", () => service.invoke(row("one").key), () => one.told === "opened" && said(service.rows) === "two"],
      ["closed by its sender, it is gone", () => two.closed(3), () => service.rows.length === 0 && service.unread === 0 && !service.waiting],

      ["dismissed, it is in the list and seen", () => {
        one = send("one", {})
        service.dismissNewest()
      }, () => up() === "" && said(service.rows) === "one" && service.unread === 0 && one.told === ""],
      ["new words bring it back up", () => one.summary = "changed", () => up() === "changed" && service.rows.length === 1],
      ["a transfer moving on does not", () => {
        two = send("copy", { appName: "Files", hints: { value: 10 } })
        service.dismissAll()
        two.hints = { value: 20 }
        two.summary = "copying"
      }, () => service.rows[0].progress === 20 && service.rows[0].summary === "copying" && up() === ""],
      ["but done, it does", () => {
        two.hints = ({})
        two.summary = "copied"
      }, () => up() === "copied"],
      ["cleared, all are gone, and their senders know", () => service.clear(service.now), () => service.rows.length === 0 && one.told === "dismissed"],

      ["with Do Not Disturb on, an app's goes to the list, a script's critical one comes", () => {
        service.setDoNotDisturb(true)
        send("one", { urgency: 2 })
        send("two", { appName: "notify-send", urgency: 2 })
      }, () => up() === "two" && said(service.rows) === "two one"],
      ["off, the one that was missed comes up", () => {
        service.dismissAll()
        service.setDoNotDisturb(false)
      }, () => up() === "one"],
      ["two missed are told as a number", () => {
        service.clear(service.now)
        service.quiet.sharing = true
        send("one", {})
        send("two", {})
        service.quiet.sharing = false
      }, () => up() === "2 notifications came" && service.rows[0].body === "while you shared the screen"],
      ["and that is gone with its toast", () => runOut("2 notifications came"), () => up() === "" && said(service.rows) === "two one" && service.unread === 2],

      ["a game in full screen holds them back", () => service.quiet.window = { fullscreen: true, appId: "steam_app_620" }, () => service.quiet.reason === "watching"],
      ["a terminal in full screen does not", () => service.quiet.window = { fullscreen: true, appId: "kitty" }, () => service.quiet.reason === ""],
      ["a browser does while it plays", () => {
        service.quiet.window = { fullscreen: true, appId: "firefox" }
        service.quiet.players = [{ isPlaying: true, desktopEntry: "firefox", identity: "Mozilla Firefox" }]
      }, () => service.quiet.reason === "watching"],
      ["and not once it pauses", () => service.quiet.players = [{ isPlaying: false, desktopEntry: "firefox", identity: "" }], () => service.quiet.reason === ""],

      ["sharing the screen takes what is up off it, but a script's critical one", () => {
        service.clear(service.now)
        send("script", { appName: "notify-send", urgency: 2 })
        send("one", {})
        send("two", { appName: "Calls", urgency: 2 })
        service.quiet.sharing = true
      }, () => up() === "script" && said(service.rows) === "two one script"],
      ["and what waits for an answer is back after it", () => service.quiet.sharing = false, () => up() === "two, script"],

      ["with the clock set back an hour, a toast still goes", () => {
        service.clear(service.now)
        send("one", {})
        service.ends[row("one").key].at += 3600000
        service.aim()
      }, () => service.ends[row("one").key].at <= Date.now() + 30000],

      ["a reply being written stays, whatever comes meanwhile", () => {
        service.clear(service.now)
        one = send("one", { hasInlineReply: true })
        service.startReply(row("one").key, service.windows[0].where)
        for (let i = 0; i < 6; i++) send("other", { appName: "App " + i })
        for (let i = 0; i < 60; i++) send("more", { appName: "More" })
      }, () => service.rows.length >= 50 && row("one")?.up === true && service.replying === row("one").key],
      ["  and is sent", () => service.reply(service.replying, "On my way"), () => one.told === "On my way" && !row("one")],

      ["a flood leaves five up and fifty in all, the rest told they ran out", () => {
        one = send("first", {})
        for (let i = 0; i < 400; i++) send("flood", { urgency: 2 })
      }, () => service.piles.length === 5 && service.rows.length === 50 && one.told === "expired"],

      ["come, changed, closed, dismissed, cleared and replied to in any order, each is where it should be", () => {
        service.clear(service.now)
        let seed = 7
        const any = list => list[(seed = seed * 16807 % 2147483647) % Math.max(1, list.length)]
        const notes = []
        sound = true
        for (let i = 0; i < 1000; i++) {
          const note = any(notes), one = any(service.now)
          any([
            () => notes.push(send("new", { appName: "App " + i % 9, urgency: i % 3, hasInlineReply: true })),
            () => notes.push(send("new", { appName: "App " + i % 7 })),
            () => { if (note) note.summary = "changed " + i },
            () => { if (note) note.closed(3) },
            () => { if (one) service.dismiss(one.key) },
            () => { if (one) service.clear([one]) },
            () => { if (one) service.startReply(one.key, service.windows[0].where) },
            () => { if (service.replying) service.reply(service.replying, i % 2 ? "Yes" : "") }
          ])()
          const keys = service.now.map(row => row.key)
          sound = sound && keys.length <= 51 && Object.keys(service.live).every(key => keys.includes(key))
            && Object.keys(service.ends).every(key => service.at(key)?.up) && (service.replying === "" || keys.includes(service.replying))
        }
      }, () => sound && service.piles.length > 0 && service.piles.length <= 6],
      ["  and cleared, none is left", () => service.clear(service.now), () => service.rows.length === 0 && !service.still
        && [service.live, service.ends, service.drafts].every(kept => Object.keys(kept).length === 0)],

      ["what is there is written down", () => {
        service.clear(service.now)
        send("read", {})
        service.dismissAll()
        send("waiting", { urgency: 2, actions: [{ identifier: "yes", text: "Yes" }] })
      }, () => kept().indexOf("waiting") > 0],
      ["the shell goes", () => service.destroy(), () => service === null],
      ["and the next has it, toast and list", () => service = maker.createObject(stage), () => up() === "waiting" && said(service.rows) === "waiting read" && service.rows[0].answers.length === 0]
    ]
    next()
  })
}
