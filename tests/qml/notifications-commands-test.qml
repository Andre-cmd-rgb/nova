// platform: wayland
// stub: bin/nova-x record
// stub: bin/nova-hyprland-focus-app record
// stub: bin/busctl busctl
// stub: bin/nova-notification-send installed
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "plugins/notifications" as Notifications
import "plugins/notifications/NotificationLogic.js" as Notes

// What a toast runs comes only from the file its sender left in Nova's
// runtime folder, which the nova-command hint names; an argv in a hint, any
// sender's, runs nothing and shows no button, and a name can reach nothing
// outside the folder. The files are the installed nova-notification-send's
// (busctl a stub that notes its call), and each notification is handed to
// the service as its server would, a stand-in with the same properties. No
// bus. A toast shows a turn after it comes, and its files are moved by jobs
// run one at a time: each step waits for the toasts it adds and for the jobs
// to be done. A command runs apart from the shell, with nothing to wait on,
// and commands run together are noted in no set order: what must run is
// waited for, and what must not is read once a mark run the same way after
// that is noted too.
ShellRoot {
  id: test

  property QtObject fakeShell: QtObject {
    property var shellConfig: ({})
    function serviceFor(id) { return null }
  }
  property var service: null
  property Item stage: Item {}
  readonly property string folder: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/notifications/"
  property var names: ({})

  Component {
    id: maker
    Notifications.Service {}
  }

  // A notification as Quickshell's server hands it over.
  Component {
    id: noteMaker
    QtObject {
      property int id: 0
      property bool tracked: false
      property string appName: "nova-action"
      property string appIcon: ""
      property string summary: "Head"
      property string body: ""
      property string image: ""
      property int urgency: 1
      property real expireTimeout: -1
      property var hints: ({})
      property var actions: []
      property int gone: 0
      signal closed(int reason)
      function expire() { gone++ }
      function dismiss() { gone++ }
    }
  }

  property int nextId: 1
  function arrive(hints, more) {
    const note = noteMaker.createObject(stage, Object.assign({ id: nextId++, hints: hints }, more || {}))
    service.arrive(note)
    return note
  }

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  FileView { id: calls; path: Quickshell.env("HOME") + "/stub-calls"; blockAllReads: true; printErrors: false }
  function called() {
    calls.reload()
    return String(calls.text() || "").split("\n").filter(line => line !== "")
  }
  function ran(words) {
    return called().filter(line => line === "nova-x " + words).length
  }

  // Whether a file of commands is there: each says something.
  FileView { id: probe; blockAllReads: true; printErrors: false }
  function exists(path) {
    probe.path = path
    probe.reload()
    return String(probe.text() || "") !== ""
  }

  // <then> once <ready> holds, looked at every 50 ms; <what> fails after 5 s.
  function when(ready, what, then) {
    waiter.ready = ready
    waiter.what = what
    waiter.then = then
    waiter.left = 100
    waiter.restart()
  }
  Timer {
    id: waiter
    property var ready: null
    property var then: null
    property string what: ""
    property int left: 0
    interval: 50
    repeat: true
    onTriggered: {
      if (ready()) {
        stop()
        then()
      } else if (--left <= 0) {
        stop()
        test.check(false, what)
        console.log("DONE")
        Qt.quit()
      }
    }
  }

  // The toasts' file jobs all done (ToastFiles runs them one at a time).
  function filed() {
    return !service.files.busy && service.files.waiting.length === 0
  }

  // <then> once <count> toasts show and the jobs are done.
  function shows(count, what, then) {
    when(() => service.toasts.count === count && filed(), what, then)
  }

  // A mark run as the service runs a command (Util.execArgv): <then> once
  // it is noted, and the jobs are done. Commands run together are noted in
  // no set order: each is noted once a login shell of its own has started,
  // which on a loaded machine takes one longer than the next, so a mark run
  // a turn after a command was noted before it. The mark is run once what
  // <noted> asks for (what must run) has been; what must not run has had
  // that long, and the mark's time, to show.
  property int marks: 0
  function ranBefore(what, then, noted) {
    when(noted || (() => true), what, () => {
      const mark = "mark-" + (++marks)
      Util.execArgv(["nova-x", mark])
      when(() => ran(mark) === 1 && filed(), what, then)
    })
  }

  // The senders: an offer with a button and a click's command, a toast with
  // a click's command, one more for do-not-disturb, a second offer with a
  // button, and a file of commands beside the folder, which no name may reach.
  Process {
    id: senders
    command: ["sh", "-c", 'nova-notification-send -u critical -- Offer b --buttons \'[{"says":"Open","argv":["nova-x","pressed"],"main":true}]\' --exec nova-x offer-clicked'
      + ' && nova-notification-send -- Saved "" --exec nova-x opened && nova-notification-send Quiet'
      + ' && nova-notification-send -u critical -- Pair b --buttons \'[{"says":"Pair","argv":["nova-x","paired"],"main":true}]\''
      + ' && umask 077 && printf %s \'{"argv":["nova-x","outside"]}\' >"$XDG_RUNTIME_DIR/nova/secret"']
    onExited: code => test.sent(code)
  }

  // The names in busctl's calls, in order.
  function sent(code) {
    const said = called().filter(line => line.startsWith("busctl\t")).map(line => {
      const w = line.split("\t")
      return w[w.indexOf("nova-command") + 2]
    })
    check(code === 0 && said.length === 4 && said.every(name => /^[0-9a-f]{32}$/.test(name)), "the senders' calls each name a file")
    names = { offer: said[0], saved: said[1], quiet: said[2], pair: said[3] }
    first()
  }

  function first() {
    // Inline commands, in the old hints and in the new one, from anyone.
    arrive({ "nova-exec-argv": "[\"nova-x\",\"inline\"]", "nova-buttons": "[{\"says\":\"Run\",\"argv\":[\"nova-x\",\"inline-button\"],\"main\":true}]" })
    arrive({ "nova-command": "[\"nova-x\",\"inline\"]" })
    arrive({ "nova-command": "../secret" })
    arrive({ "nova-command": "../../" + Quickshell.env("XDG_RUNTIME_DIR").replace(/^\//, "") + "/nova/secret" })
    shows(4, "the four show", second)
  }

  function second() {
    var shown = []
    for (var i = 0; i < service.toasts.count; i++) shown.push(service.toasts.get(i))
    check(shown.length === 4 && shown.every(row => row.buttons === "" && row.execArgv === ""), "an argv in a hint, or a name that is none, shows no button and has no command")
    service.press(0, 0)
    while (service.toasts.count > 0) service.invoke(0)
    ranBefore("what they ran is noted", third)
  }

  property var offer: null
  property string offerStem: ""
  function third() {
    check(ran("inline") === 0 && ran("inline-button") === 0 && ran("outside") === 0, "and runs nothing, pressed or clicked")
    offer = arrive({ "nova-command": names.offer }, { urgency: 2 })
    shows(1, "the offer shows", fourth)
  }

  function fourth() {
    const row = service.toasts.get(0)
    offerStem = Notes.stem(row)
    check(Notes.buttonsOf(row.buttons).length === 1 && Notes.buttonsOf(row.buttons)[0].says === "Open", "a command placed the right way: its button shows")
    check(!exists(folder + names.offer) && exists(folder + offerStem + ".json"), "its file is the toast's now, claimed")
    // The same name again, from another notification: claimed already. And
    // a name of no file, read right after the offer's.
    arrive({ "nova-command": names.offer })
    arrive({ "nova-command": "f".repeat(32) })
    shows(3, "the two more show", fifth)
  }

  function fifth() {
    check(service.toasts.count === 3 && service.toasts.get(1).buttons === "", "a name claimed once gives another notification nothing")
    check(service.toasts.get(0).buttons === "" && service.toasts.get(0).execArgv === "", "nor does a name of no file, read after one that had")
    service.dismiss(0)
    service.dismiss(0)
    service.press(0, 0)
    ranBefore("what the button ran is noted", sixth, () => ran("pressed") >= 1)
  }

  function sixth() {
    check(ran("pressed") === 1 && ran("offer-clicked") === 0, "its button runs its command, once")
    check(offer.gone === 1 && !exists(folder + offerStem + ".json"), "and the offer is gone, and its file with it")
    arrive({ "nova-command": names.saved })
    shows(1, "the toast with a click's command shows", seventh)
  }

  property string savedStem: ""
  function seventh() {
    savedStem = Notes.stem(service.toasts.get(0))
    service.invoke(0)
    ranBefore("what the click ran is noted", eighth, () => ran("opened") >= 1)
  }

  function eighth() {
    check(ran("opened") === 1, "a click runs its command, once")
    check(exists(folder + savedStem + ".json"), "a toast gone to the history keeps its file, for a replay")
    const parts = savedStem.split("-")
    service.replay([
      Notes.historyRow({ id: Number(parts[1]), timestamp: Number(parts[0]), app: "Saved", summary: "Saved" }),
      Notes.historyRow({ id: 99, timestamp: 1, app: "nova-action", summary: "Old", execArgv: "[\"nova-x\",\"from-file\"]" })
    ])
    service.invoke(0)
    service.invoke(0)
    ranBefore("what the replayed clicks ran is noted", ninth, () => ran("opened") >= 2)
  }

  function ninth() {
    check(ran("opened") === 2 && ran("from-file") === 0, "a toast from before runs what its kept file says, and a command written in a toast's file runs nothing")
    service.setDoNotDisturb(true)
    arrive({}, { summary: "Forged" })
    arrive({ "nova-command": names.quiet }, { summary: "Own" })
    // Each shows a turn after it came, in the order they came.
    when(() => service.toasts.count >= 1 && filed(), "Nova's own shows", tenth)
  }

  function tenth() {
    var shown = []
    for (var i = 0; i < service.toasts.count; i++) shown.push(service.toasts.get(i).summary)
    check(JSON.stringify(shown) === JSON.stringify(["Own"]), "do-not-disturb lets Nova's own through, not one that only calls itself nova-action")
    service.dismissAll()
    service.setDoNotDisturb(false)
    pair = arrive({ "nova-command": names.pair }, { urgency: 2, summary: "Pair" })
    shows(1, "the second offer shows", eleventh)
  }

  // A Nova offer up, and then more notifications than ever show at once,
  // each naming a file that is not there, as any program may send them.
  property var pair: null
  function eleventh() {
    check(Notes.buttonsOf(service.toasts.get(0).buttons).length === 1, "an offer of Nova's shows its button")
    for (var i = 0; i < 70; i++) arrive({ "nova-command": (i + 1).toString(16).padStart(32, "0") }, { summary: "Made up " + i })
    when(() => service.indexWhere(row => row.summary === "Made up 69") >= 0 && filed(), "the seventy come", twelfth)
  }

  function twelfth() {
    // Its sender changes it in place: it is drawn anew, its claim asked again.
    pair.summary = "Pair now"
    when(() => service.indexWhere(row => row.summary === "Pair now") >= 0 && filed(), "the offer drawn anew", thirteenth)
  }

  function thirteenth() {
    const at = service.indexWhere(row => row.summary === "Pair now")
    check(at >= 0 && Notes.buttonsOf(service.toasts.get(at).buttons).length === 1,
      "seventy notifications naming files that are not there do not take a live offer's button away")
    service.press(at, 0)
    ranBefore("what the button ran is noted", fourteenth, () => ran("paired") >= 1)
  }

  function fourteenth() {
    check(ran("paired") === 1, "and the button still runs its command, once")
    service.dismissAll()
    console.log("DONE")
    Qt.quit()
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(() => {
    service = maker.createObject(stage, { shell: fakeShell })
    senders.running = true
  })
}
