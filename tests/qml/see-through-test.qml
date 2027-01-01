import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/bar" as Bar

// The ink and shade of a see-through bar (SeeThrough), against a stub picker
// that reads the "background" as it starts and, the first time, holds its
// answer until the test lets it go. A change while it runs makes its answer
// stale: the bar must drop it, ask again, and show the ink and shade for the
// background as it is now. Each step waits for what it checks: the picker
// holding, the bar marking its answer stale, the new answer shown.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  property bool ran: false
  // Every ink the bar has shown, in turn.
  property var inks: []

  Bar.SeeThrough {
    id: seeThrough
    pickCommand: [test.home + "/pick"]
    screens: ["1200x1920", "1920x1200=/night sky.jpg"]
    thickness: 26
    text: "#ffffff"
    backdrop: "#000000"
    onColourChanged: test.inks = test.inks.concat([String(colour)])
  }

  FileView {
    id: wall
    path: test.home + "/wall"
    preload: false
    printErrors: false
  }

  FileView {
    id: asked
    path: test.home + "/asked"
    preload: false
    printErrors: false
    blockAllReads: true
  }

  FileView {
    id: pick
    path: test.home + "/pick"
    preload: false
    printErrors: false
    onSaved: executable.running = true
  }

  // Lets the held picker answer.
  FileView {
    id: go
    path: test.home + "/go"
    preload: false
    printErrors: false
  }

  // Written by the picker that holds.
  FileView {
    id: held
    path: test.home + "/held"
    preload: false
    printErrors: false
    blockAllReads: true
  }

  function holding() {
    held.reload()
    return String(held.text()).trim() === "held"
  }

  Process {
    id: executable
    command: ["chmod", "+x", test.home + "/pick"]
    onExited: wall.setText("#111111 #eeeeee 0.10\n")
  }

  Connections {
    target: wall
    function onSaved() {
      if (!test.ran) test.begin()
      else test.when(() => seeThrough.stale, "the change while the picker runs makes its answer stale", () => go.setText("go\n"))
    }
  }

  function check(name, got, want) {
    console.log((got === want ? "ok   " : "FAIL ") + name + (got === want ? "" : ": got " + got + ", want " + want))
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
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
        test.check(what, false, true)
        test.finish()
      }
    }
  }

  // The stub answers what the "background" held as it started, and keeps
  // what it was asked with; the first one says it holds, and answers once
  // it is let go (or after 10 s, so that a test that failed leaves none).
  Component.onCompleted: pick.setText('#!/bin/sh\nread -r answer <"$HOME/wall"\necho "$*" >"$HOME/asked"\nif [ ! -e "$HOME/held" ]; then\n  echo held >"$HOME/held"\n  i=0\n  while [ ! -e "$HOME/go" ] && [ $i -lt 200 ]; do sleep 0.05; i=$((i + 1)); done\nfi\necho "$answer"\n')

  // Switched on, the picker starts; while it holds, the wallpaper changes,
  // and the bar's depth with it.
  function begin() {
    ran = true
    seeThrough.want(true)
    when(() => holding(), "switched on, the picker runs", () => {
      wall.setText("#222222 #dddddd 0.40\n")
      seeThrough.thickness = 30
    })
  }

  // Let go, it answers for the background as it was; asked again, for the
  // one there now.
  Connections {
    target: go
    function onSaved() {
      test.when(() => seeThrough.shown, "see-through once the picker answers", test.shown)
    }
  }

  function shown() {
    check("see-through once the picker answers", seeThrough.shown, true)
    check("  in the ink for the background as it is now", String(seeThrough.colour), "#222222")
    check("  the stale answer never shown", inks.indexOf("#111111"), -1)
    check("  with its shade", String(seeThrough.shade), "#dddddd")
    check("  at its strength", seeThrough.strength, 0.4)
    asked.reload()
    check("  asked with the top, the bar's depth, every screen and the theme's two colours", asked.text().trim(), "top 30 #ffffff #000000 1200x1920 1920x1200=/night sky.jpg")
    seeThrough.answered("not an answer")
    check("an answer that is not one changes nothing", String(seeThrough.colour), "#222222")
    seeThrough.early = true
    seeThrough.answered("#333333 #cccccc 0.20")
    check("the last background still on the screen: its ink stays", String(seeThrough.colour), "#222222")
    seeThrough.early = false
    check("  and the next one's comes with it", String(seeThrough.colour), "#333333")
    seeThrough.want(false)
    check("solid again: no shade", seeThrough.strength, 0)
    check("  and the theme's text", String(seeThrough.colour), "#ffffff")
    finish()
  }
}
