// platform: wayland
// bus: session
// stub: bin/nova-hyprland-focus-app record
// stub: bin/reopen record
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/notifications" as Notifications

// The notifications as apps on the bus meet them: what the server says it
// can do, what an app hears as its notification is answered, and the commands
// that Nova's own sender, and no one else, can put on one.
ShellRoot {
  id: test

  property QtObject shell: QtObject {
    property var shellConfig: ({})
    property var bar: null
    function serviceFor(id) { return null }
  }
  Notifications.Service {
    id: service
    shell: test.shell
  }

  readonly property string bus: "org.freedesktop.Notifications"
  // What the server told the apps, as gdbus prints it, a line each.
  property var told: []
  Process {
    running: true
    command: ["gdbus", "monitor", "--session", "--dest", test.bus]
    stdout: SplitParser { onRead: line => test.told = test.told.concat([line]) }
  }
  function heard(words) {
    return told.some(line => line.indexOf(words) >= 0)
  }

  // A program run, and what it said.
  property string answer: ""
  Process {
    id: program
    stdout: StdioCollector { onStreamFinished: test.answer = text.trim() }
  }
  function start(argv) {
    answer = ""
    program.command = argv
    program.running = true
  }
  function call(method, words) {
    start(["gdbus", "call", "--session", "--dest", bus, "--object-path", "/org/freedesktop/Notifications", "--method", bus + "." + method].concat(words || []))
  }
  function notify(replaces, summary, actions, hints) {
    call("Notify", ["Chat", String(replaces), "", summary, "", actions || "@as []", hints || "@a{sv} {}", "int32 -1"])
  }
  readonly property string sender: Quickshell.env("TEST_PLUGINS") + "/../../../../lib/nova/bin/nova-notification-send"

  FileView {
    id: calls
    path: Quickshell.env("HOME") + "/stub-calls"
    blockAllReads: true
    printErrors: false
  }
  function ran() {
    calls.reload()
    return calls.text()
  }
  Process {
    id: lister
    command: ["sh", "-c", "ls \"$XDG_RUNTIME_DIR/nova/notifications\" | grep -v rows.json"]
    property string files: "?"
    stdout: StdioCollector { onStreamFinished: lister.files = text.trim() }
  }

  function row(summary) {
    return service.rows.find(row => row.summary === summary) || null
  }

  Waiter {
    id: waiter
    seconds: 8
  }

  property var steps: [
    ["the server answers, and says what it can do", () => call("GetCapabilities"),
      () => ["actions", "body-hyperlinks", "body-markup", "inline-reply", "persistence"].every(word => answer.indexOf("'" + word + "'") > 0)],
    ["a notification's buttons and its reply are on it", () => notify(0, "one", "['default','Open','yes','Yes','inline-reply','Reply']"),
      () => row("one")?.answers.length === 1 && row("one").answers[0].says === "Yes" && row("one").reply === "Reply"],
    ["a button pressed in the list tells the app, and ends it", () => {
      service.dismissAll()
      service.press(row("one").key, 0)
    }, () => heard("ActionInvoked (uint32 1, 'yes')") && heard("NotificationClosed (uint32 1, uint32 2)") && !row("one")],
    ["a reply reaches the app", () => notify(0, "two", "['inline-reply','Reply']"), () => row("two") !== null],
    ["  as it was written", () => service.reply(row("two").key, "On my way"), () => heard("NotificationReplied (uint32 2, 'On my way')") && !row("two")],
    ["a toast that is dismissed stays open to its app", () => notify(0, "three"), () => row("three") !== null],
    ["  till it is cleared", () => {
      service.dismissAll()
      service.clear([row("three")])
    }, () => heard("NotificationClosed (uint32 3, uint32 2)")],
    ["one only passing ends with its toast", () => notify(0, "four", "", "{'transient': <true>}"), () => row("four")?.up === true],
    ["  and is not kept", () => service.dismissAll(), () => heard("NotificationClosed (uint32 4, uint32 2)") && !row("four")],
    ["an app closes its own", () => notify(0, "five"), () => row("five") !== null],
    ["  and it is gone", () => call("CloseNotification", ["5"]), () => !row("five")],

    ["Nova's sender puts a command on a toast", () => start([sender, "-p", "-u", "normal", "--", "six", "", "--button", "Reopen", "--exec", "reopen", "a", "b c"]),
      () => answer === "6" && row("six")?.own === true && row("six").answers[0].says === "Reopen"],
    ["  and leaves no file of it", () => lister.running = true, () => lister.files === ""],
    ["  which a press runs", () => service.press(row("six").key, 0), () => ran() === "reopen a b c\n" && !row("six")],
    ["another", () => start([sender, "-p", "-u", "normal", "--", "seven", "", "--exec", "reopen", "never"]), () => answer === "7" && row("seven")?.run !== null],
    ["a program that takes its place does not take its command", () => notify(7, "eight"), () => row("eight")?.own === false && row("eight").run === null],
    ["  and a click brings that program forward", () => service.invoke(row("eight").key), () => ran() === "reopen a b c\nnova-hyprland-focus-app Chat\n"],
    ["one whose name would be a pattern", () => call("Notify", ["Note++ (2)", "0", "", "nine", "", "@as []", "@a{sv} {}", "int32 -1"]), () => row("nine") !== null],
    ["  is looked for by its name", () => service.invoke(row("nine").key), () => ran().endsWith("\nnova-hyprland-focus-app Note\\+\\+ \\(2\\)\n")]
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

  // Once the server has its name, and the monitor hears.
  Component.onCompleted: Qt.callLater(() => {
    gate.running = true
  })
  Process {
    id: gate
    command: ["gdbus", "wait", "--session", "--timeout", "20", test.bus]
    onExited: waiter.when(() => test.told.length > 0, "the server has its name", test.next)
  }
}
