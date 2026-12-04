// stub: bin/nova-privacy nova-privacy
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import qs.Commons
import "plugins/settings" as Settings

// Settings → Privacy against a stub of nova-privacy and PipeWire links that
// are plain objects: the apps that use the microphone and the camera now,
// only said, a muted recording too; a sandboxed app's switch for each answer the
// permission store keeps, which runs nova privacy allow or deny and shows
// at once; Reset, offered where there is something to forget; what uses
// the location; the one line on apps that are not sandboxed; and a change
// that fails said so.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")

  function same(got, want, what) {
    const equal = JSON.stringify(got) === JSON.stringify(want)
    console.log((equal ? "ok   " : "FAIL ") + what + (equal ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  // An item is shown only under one that is (a page with no parent turns
  // hidden at its first change).
  property Item stage: Item {
    width: 600
    Settings.PrivacyView { id: page; width: 600; shell: test.fakeShell }
  }

  // The shell's app library, whose icons are files: every app's is the
  // Calculator's.
  property QtObject fakeShell: QtObject {
    function serviceFor(id) { return id === "nova.weather" ? test : null }
    property QtObject appLibrary: QtObject {
      function iconSource(name) { return "file://" + Quickshell.env("TEST_PLUGINS") + "/../../../icons/hicolor/scalable/apps/nova-calculator.svg" }
    }
  }

  FileView { id: ranFile; path: test.home + "/privacy-ran"; blockAllReads: true; printErrors: false }
  property bool failing: false
  FileView { id: failFile; path: test.home + "/privacy-fail"; printErrors: false; onSaved: test.failing = true }

  function ran() {
    ranFile.reload()
    return ranFile.text().trim().split("\n").filter(line => line !== "")
  }

  function all(item, test) {
    let found = []
    for (const child of item.children) {
      if (test(child)) found.push(child)
      found = found.concat(all(child, test))
    }
    return found
  }
  function find(item, test) { return all(item, test)[0] || null }

  // The page's switches, shown: [label, on, detail].
  function switches() {
    return all(page, item => item.checked !== undefined && item.label !== undefined && item.visible && item.parent.visible)
      .map(item => [item.label, item.checked, item.detail])
  }
  function switchFor(label) {
    return find(page, item => item.checked !== undefined && item.label === label && item.visible)
  }
  // Its lines, shown: [label, detail].
  function lines() {
    return all(page, item => item.control !== undefined && item.label !== undefined && item.visible && item.parent.visible)
      .map(item => [item.label, item.detail])
  }
  function button(text, near) {
    return find(near || page, item => item.text === text && typeof item.clicked === "function" && item.visible)
  }
  function line(label) {
    return find(page, item => item.control !== undefined && item.label === label && item.visible)
  }
  function shownText(text) {
    return !!find(page, item => item.text === text && item.visible)
  }

  readonly property var firefox: ({ id: 100, name: "Firefox", description: "", type: 1 | 8 | 4, ready: true,
    properties: { "application.name": "Firefox" }, audio: { muted: false } })
  readonly property var mic: ({ id: 40, name: "alsa_input.usb", description: "", type: 1 | 8, ready: true, properties: {}, audio: { muted: false } })

  property var steps: []
  function go(list) {
    steps = list
    advance()
  }
  function advance() {
    if (steps.length === 0) {
      console.log("DONE")
      Qt.quit()
      return
    }
    const step = steps.shift()
    if (typeof step === "function") {
      step()
      Qt.callLater(advance)
    } else {
      waiter.step = step
      waiter.tries = 0
      waiter.restart()
    }
  }

  Timer {
    id: waiter
    property var step: null
    property int tries: 0
    interval: 50
    repeat: true
    onTriggered: {
      if (step.until()) {
        stop()
        test.advance()
      } else if (++tries > 100) {
        stop()
        test.same(false, true, step.what)
        test.steps = []
        console.log("DONE")
        Qt.quit()
      }
    }
  }

  function until(cond, what) { return { until: cond, what: what } }

  Component.onCompleted: {
    Privacy.entries = []
    Privacy.groups = []
    Qt.callLater(go, [
      until(() => page.listed, "the page reads nova privacy"),
      () => {
        same(lines().filter(l => l[0] === "Not in use").length, 3, "the camera, the microphone and screen sharing: not in use")
        same(switches(), [
          ["org.example.Camera", true, ""],
          ["org.example.Maps", false, ""],
          ["org.example.Camera", false, "Asks first"]
        ], "a switch for each answer: the camera allowed, the location not, notifications asked each time")
        same(lines().filter(l => l[0].startsWith("org.example.")), [
          ["org.example.Camera", ""],
          ["org.example.Maps", "Uses the microphone without asking"],
          ["org.example.Quiet", "Has asked for nothing"]
        ], "the sandboxed apps, with what they use without asking")
        same(button("Reset", line("org.example.Quiet")).enabled, false, "Reset is offered only where there is something to forget")
        same(lines().filter(l => ["Location services", "Weather", "Night light"].indexOf(l[0]) >= 0), [
          ["Location services", "Nova has no location service. A website can still ask your browser where you are; the browser asks you first."],
          ["Weather", "Finds your town from your network address, through wttr.in"]
        ], "the location: no location service, and the weather's own way")
        page.nightlight = { schedule: "sunset" }
        same(line("Night light").detail, "Follows sunset and sunrise in Rome, the weather's place or the time zone's city", "the night light, where it follows the sun")
        same(shownText("Apps installed from Arch's packages are not sandboxed: they can use the camera, the microphone and the screen without asking."), true,
          "one line on the apps that are not sandboxed")

        Privacy.entries = [{ id: "firefox", name: "Firefox", icon: "firefox", startupClass: "", command: ["firefox"] }]
        Privacy.groups = [{ source: mic, target: firefox, state: PwLinkState.Active }]
        same(line("Firefox").detail, "In use now", "an app recording shows under the microphone")
      },
      until(() => !!find(line("Firefox"), item => item.status === Image.Ready && item.visible && item.width > 0), "  with its app's icon"),
      () => {
        same(button("Mute", line("Firefox")), null, "  and nothing to change it with: a mute would last")
        firefox.audio.muted = true
        Privacy.groups = [{ source: mic, target: firefox, state: PwLinkState.Active }]
        same(line("Firefox").detail, "In use now, muted", "a muted recording is said so")
        firefox.audio.muted = false
        Privacy.groups = []

        switchFor("org.example.Maps").clicked()
        same(switches()[1], ["org.example.Maps", true, ""], "a switch turned shows at once")
      },
      until(() => ran().length === 1, "the switch runs nova privacy"),
      () => {
        same(ran(), ["allow org.example.Maps location"], "  allow, with the app and the permission")
        button("Reset", line("org.example.Camera")).clicked()
        same(switches().map(s => s[0]), ["org.example.Maps"], "Reset forgets the app's answers at once")
      },
      until(() => ran().length === 2, "Reset runs nova privacy"),
      () => {
        same(ran()[1], "reset org.example.Camera", "  reset, with the app")
        failFile.setText("yes\n")
      },
      until(() => test.failing, "the stub is told to fail"),
      () => switchFor("org.example.Maps").clicked(),
      until(() => page.failure !== "", "a change that fails is said"),
      () => same(shownText("The permission store refused the change."), true, "  in one line, with nova privacy's reason"),
      until(() => !switchFor("org.example.Maps").checked, "  and undone as the page reads the answers again"),
    ])
  }
}
