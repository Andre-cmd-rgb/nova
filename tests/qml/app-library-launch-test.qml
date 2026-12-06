// platform: wayland
// stub: bin/nova-launch record
// stub: bin/nova-shell record
// on Arch's Quickshell: a launch reads no desktop entry
import QtQuick
import Quickshell
import Quickshell.Io
import "services"
import "lib"

// A launch slow to show: the shell's own OSD is called up two seconds after
// it, no window having come, and put away fifteen seconds after it, both in
// the shell (shell.summon, shell.hide), as the volume's and the media's are.
// Until 12-07 each was a `nova-shell osd` run, a program started to reach
// the shell it was run from. The app is started all the same, by
// nova-launch.
ShellRoot {
  id: test

  property var library: null
  property var calls: []
  property real launched: 0
  property Item stage: Item {}

  // What the library reaches of the shell.
  readonly property var shell: ({
    summon: function(id, payload) {
      test.calls = test.calls.concat([{ what: "summon", id: id, payload: payload, at: Date.now() }])
      return true
    },
    hide: function(id) {
      test.calls = test.calls.concat([{ what: "hide", id: id, at: Date.now() }])
      return true
    }
  })

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  Waiter {
    id: waiter
    seconds: 20
  }

  FileView { id: callsFile; path: Quickshell.env("HOME") + "/stub-calls"; blockAllReads: true; printErrors: false }

  function commands() {
    callsFile.reload()
    return callsFile.text().trim()
  }

  Component {
    id: made
    AppLibrary {}
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(begin)

  function begin() {
    library = made.createObject(stage, { novaPath: Quickshell.env("TEST_PLUGINS") + "/../..", shell: test.shell })
    launched = Date.now()
    library.launch("nova-slow", "Slow")
    waiter.when(() => commands() === "nova-launch -- nova-slow.desktop", "the app is started by nova-launch", shown)
  }

  function shown() {
    waiter.when(() => calls.length > 0, "the OSD is called up for a launch with no window after it", () => {
      const first = calls[0]
      let payload = null
      try {
        payload = JSON.parse(first.payload)
      } catch (e) {}
      check(first.what === "summon" && first.id === "nova.osd", "it is the shell's OSD, called up in the shell")
      check(!!payload && payload.message === "Launching Slow…" && payload.icon === "󱓞" && payload.duration === 0,
        "it says what is launching, and stays until it is put away")
      // The two seconds are the behaviour: measured, not slept through.
      check(first.at - launched >= 1900, "it comes two seconds after the launch (" + (first.at - launched) + " ms)")
      waiter.when(() => calls.length > 1, "the OSD is put away fifteen seconds after the launch", gone)
    })
  }

  function gone() {
    const last = calls[1]
    check(last.what === "hide" && last.id === "nova.osd", "it is put away in the shell")
    check(last.at - launched >= 14900, "fifteen seconds after the launch (" + (last.at - launched) + " ms)")
    check(calls.length === 2, "nothing else is asked of the shell")
    check(commands() === "nova-launch -- nova-slow.desktop", "no command is run for the OSD: " + commands())
    finish()
  }
}
