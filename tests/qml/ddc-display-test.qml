// stub: bin/brightnessctl record
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/services/keys" as Keys

// The brightness keys against a stand-in for a monitor's commands, each of
// which takes 0.3 s, and against a laptop panel's. A burst of presses moves the
// OSD at once and ends on the last level, with two commands and never two
// together. A monitor without DDC/CI says so, and is then left alone. One
// failure of a monitor that has answered is read afresh at the next press.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  property var shown: []
  property int unavailable: 0

  Waiter { id: waiter; seconds: 10 }

  function check(name, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  // The monitor: its level in ~/level out of 50, its bus 7; no level is no
  // DDC/CI, and ~/fail fails the next command. Each command is a line of
  // ~/calls as it starts, and "end" as it ends.
  readonly property string monitorScript: `#!/bin/sh
cd "$HOME"
if [ "$1" = DP-5 ]; then echo read $2 >>calls; else for last; do :; done; echo "set $last" >>calls; fi
sleep 0.3
echo end >>calls
[ -e level ] || exit 1
if [ -e fail ]; then rm fail; exit 1; fi
if [ "$1" = DP-5 ]; then echo "7 $(cat level) 50 0"; else echo "$last" >level; fi
`

  function sh(script, then) {
    const run = shell.createObject(test, { command: ["sh", "-c", "cd; " + script] })
    run.exited.connect(() => Qt.callLater(then))
    run.running = true
  }

  Component { id: shell; Process {} }

  FileView { id: file; blockAllReads: true; printErrors: false }

  function read(name) {
    file.path = test.home + "/" + name
    file.reload()
    return file.text().trim()
  }

  Keys.DdcDisplay {
    id: monitor
    monitor: "DP-5"
    helper: test.home + "/monitor"
    ddcutil: test.home + "/monitor"
    onShown: percent => test.shown = test.shown.concat([percent])
    onUnavailable: test.unavailable++
  }

  function idle() {
    return !monitor.busy && monitor.wanted < 0
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(() => {
    script.setText(monitorScript)
    sh("chmod +x monitor; echo 25 >level; mkdir light; echo 100 >light/brightness", first)
  })

  FileView { id: script; path: test.home + "/monitor"; blockWrites: true; printErrors: false }

  function first() {
    check("a first press asks for more", monitor.press("up"), true)
    monitor.press("up")
    monitor.press("down-fine")
    check("and shows nothing until the monitor says where it is", shown, [])
    waiter.when(idle, "the first presses are answered", () => {
      check("read, then set to where the keys led", [read("calls").split("\n"), shown, read("level")], [["read", "end", "set 30", "end"], [59], "30"])
      burst()
    })
  }

  function burst() {
    sh(": >calls", () => {
      shown = []
      for (let i = 0; i < 6; i++) monitor.press("up")
      check("a burst moves the OSD at once, a step a press", shown, [64, 69, 74, 79, 84, 89])
      waiter.when(idle, "the burst is set", () => {
        check("with its first and its last level, one after the other", [read("calls").split("\n"), read("level")], [["set 32", "end", "set 45", "end"], "45"])
        failure()
      })
    })
  }

  function failure() {
    sh("touch fail", () => {
      monitor.press("down")
      waiter.when(idle, "a command that fails", () => {
        check("says nothing of it, and forgets the level", [unavailable, monitor.level, monitor.reachable], [0, -1, true])
        shown = []
        sh(": >calls", () => {
          monitor.press("down")
          waiter.when(idle, "the next press", () => {
            check("is read afresh, from the bus it was on", [read("calls").split("\n")[0], shown], ["read 7", [85]])
            slider()
          })
        })
      })
    })
  }

  function slider() {
    shown = []
    monitor.set(20)
    waiter.when(idle, "a level from the slider", () => {
      check("is set with no OSD", [read("level"), shown, monitor.level], ["10", [], 20])
      replaced()
    })
  }

  Component { id: another; Keys.DdcDisplay { monitor: "DP-5"; helper: test.home + "/monitor"; ddcutil: helper; onUnavailable: test.unavailable++ } }

  function replaced() {
    sh("rm level; : >calls", () => {
      const none = another.createObject(test)
      none.press("up")
      waiter.when(() => !none.busy, "a monitor without DDC/CI", () => {
        check("says so", [unavailable, none.reachable, none.level], [1, false, -1])
        check("again at the next press, which stops a held key", [none.press("up"), unavailable], [false, 2])
        check("and is asked nothing more for now", [none.busy, read("calls").split("\n").length], [false, 2])
        none.failed = Date.now() + 3600000
        none.press("up")
        check("but is again where the clock was set back since", none.busy, true)
        waiter.when(() => !none.busy, "asked again", panel)
      })
    })
  }

  Keys.Backlight {
    id: backlight
    folder: test.home + "/light"
    device: "amdgpu_bl1"
    max: 400
    onShown: percent => test.shown = test.shown.concat([percent])
  }

  function panel() {
    shown = []
    check("a laptop's panel steps at once", [backlight.press("up"), backlight.press("up"), backlight.press("min")], [true, true, false])
    check("from where its file says", shown, [30, 35, 1])
    waiter.when(() => !backlight.setter.busy(), "its levels are set", () => {
      check("one brightnessctl at a time, the last level last", read("stub-calls").split("\n"),
        ["brightnessctl -q -d amdgpu_bl1 set 120", "brightnessctl -q -d amdgpu_bl1 set 4"])
      finish()
    })
  }
}
