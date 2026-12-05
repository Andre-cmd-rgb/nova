import QtQuick
import Quickshell
import "plugins/settings"
import "lib"

// Settings reads the displays again as Hyprland says they changed
// (DisplaysWatch, which Settings' Panel.qml has while its window is open):
// a burst of events (a dock's displays coming, the rules Nova's displays.lua
// sends) is one read, 300 ms after the last of them; an event that does not
// touch the displays, or one heard while the window is closed, is none.
ShellRoot {
  id: test

  property int reads: 0
  property real lastHeard: 0
  property real readAt: 0

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  Waiter { id: waiter }

  DisplaysWatch {
    id: watch
    active: true
    onReread: {
      test.reads += 1
      test.readAt = Date.now()
    }
  }

  function burst() {
    watch.heard("monitoraddedv2", "3,DP-5,Lenovo Group Limited L27h-4A UPHTD4K5")
    watch.heard("monitoradded", "DP-5")
    watch.heard("custom", "nova-displays")
    lastHeard = Date.now()
    check(watch.soon.running, "a burst starts the wait for its read")
    waiter.when(() => reads === 1, "the burst is read once", () => {
      check(readAt - lastHeard >= 280, "300 ms after its last event: " + (readAt - lastHeard) + " ms")
      waiter.stays(() => reads === 1 && !watch.soon.running, "and once only", others)
    })
  }

  function others() {
    watch.heard("workspace", "2")
    watch.heard("custom", "something-else")
    watch.heard("focusedmon", "DP-5,2")
    check(!watch.soon.running, "events that do not touch the displays read nothing")
    watch.heard("configreloaded", "")
    check(watch.soon.running, "the config loaded again (the lid, a change going back) is read")
    watch.active = false
    check(!watch.soon.running, "the window closed: a read waiting is dropped")
    watch.heard("monitorremoved", "DP-5")
    check(!watch.soon.running, "and nothing heard while closed is read")
    waiter.stays(() => reads === 1, "nothing read while closed", finish)
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(burst)
}
