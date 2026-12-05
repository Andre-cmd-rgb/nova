// stub: bin/nova-brightness-display-ddc ddc-brightness
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/services/keys" as Keys

// An external display's brightness keys (DdcDisplay.qml), against a
// nova-brightness-display-ddc stub whose every command takes 0.3 s. The
// first press reads the display and steps in one command. A burst of presses
// moves the OSD at once, keeps one command at a time for the display, and
// ends with the last level set, in no more than two commands. Presses while
// the first reading runs are taken once it answers. Two displays each have a
// command of their own at the same time. A display without DDC/CI says so,
// stops a held key, and presses just after start nothing. A display that
// came or went is read afresh. A display that has answered lets one failure
// pass, saying nothing and keeping no key off; two in a row say so. A key
// held through a slow first reading adds four steps at most. A command that
// hangs is stopped past the display's limit, with what it started, and the
// display is read afresh after it. A command that fails as its monitor is
// replugged says nothing of the new monitor, and a press since reads it.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  property var shown: ({})
  property var unavailable: ({})

  // A step can be two commands of 0.3 s each, and a busy computer starts
  // them slowly: ten seconds for each, which a passing run never waits.
  Waiter {
    id: waiter
    seconds: 10
  }

  function check(name, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  FileView {
    id: callsFile
    path: test.home + "/ddc-calls"
    blockAllReads: true
    printErrors: false
  }

  function calls(monitor) {
    callsFile.reload()
    return callsFile.text().split("\n").filter(line => line !== "" && (!monitor || line.split(" ")[1] === monitor))
  }

  // What the display's file says now.
  function level(monitor) {
    levelFile.path = test.home + "/ddc/" + monitor
    levelFile.reload()
    return parseInt(levelFile.text(), 10)
  }

  FileView {
    id: levelFile
    blockAllReads: true
    printErrors: false
  }

  // Whether no display's command runs, nor comes, and every start has ended.
  function settled() {
    const lines = calls()
    return displays.every(d => !d.busy && d.wanted < 0) &&
      lines.filter(l => l.startsWith("start")).length === lines.filter(l => l.startsWith("end")).length
  }

  // Whether the display ever had two commands at once: a start before the
  // end of the one before.
  function overlapped(monitor) {
    let open = 0
    for (const line of calls(monitor)) {
      open += line.startsWith("start") ? 1 : -1
      if (open > 1) return true
    }
    return false
  }

  Component {
    id: ddcDisplay
    Keys.DdcDisplay {}
  }

  property var displays: []

  function display(monitor, percent) {
    if (percent !== undefined) write.run(monitor, percent)
    const made = ddcDisplay.createObject(test, { monitor: monitor })
    made.shown.connect(p => { test.shown[monitor] = (test.shown[monitor] || []).concat([p]) })
    made.unavailable.connect(() => { test.unavailable[monitor] = (test.unavailable[monitor] || 0) + 1 })
    displays.push(made)
    return made
  }

  Process {
    id: write
    function run(monitor, percent) {
      command = ["sh", "-c", "mkdir -p \"$HOME/ddc\" && echo " + percent + " >\"$HOME/ddc/" + monitor + "\""]
      startDetached()
    }
  }

  property var dp

  Component.onCompleted: {
    dp = display("DP-5", 50)
    waiter.when(() => level("DP-5") === 50, "the display's level is written", first)
  }

  function first() {
    check("a first press asks for more", dp.press("up"), true)
    waiter.when(() => settled() && (shown["DP-5"] || []).length === 1, "a first press is answered", function () {
      check("it reads the display and steps in one command", calls("DP-5"), ["start DP-5 +5%", "end DP-5"])
      check("the OSD shows what the display said", shown["DP-5"], [55])
      burst()
    })
  }

  function burst() {
    shown["DP-5"] = []
    for (let i = 0; i < 6; i++) dp.press("up")
    check("a burst moves the OSD at once, a step a press", shown["DP-5"], [60, 65, 70, 75, 80, 85])
    waiter.when(() => settled() && level("DP-5") === 85, "the burst's last level is set", function () {
      const sets = calls("DP-5").slice(2).filter(l => l.startsWith("start"))
      check("in two commands, the first and the last", sets, ["start DP-5 60%", "start DP-5 85%"])
      check("never two at once for the display", overlapped("DP-5"), false)
      reading()
    })
  }

  property var hdmi

  function reading() {
    hdmi = display("HDMI-A-1", 30)
    waiter.when(() => level("HDMI-A-1") === 30, "the second display's level is written", function () {
      hdmi.press("up")
      hdmi.press("up")
      hdmi.press("down-fine")
      check("presses while the level is read show nothing yet", shown["HDMI-A-1"] || [], [])
      waiter.when(() => settled() && level("HDMI-A-1") === 39, "presses during the reading are set", function () {
        check("taken once it answers, in one more command", calls("HDMI-A-1").filter(l => l.startsWith("start")),
          ["start HDMI-A-1 +5%", "start HDMI-A-1 39%"])
        check("the OSD shows the answer, then all the keys", shown["HDMI-A-1"], [39])
        together()
      })
    })
  }

  function together() {
    const before = calls().length
    dp.forget()
    hdmi.forget()
    dp.press("down")
    hdmi.press("down")
    waiter.when(() => settled() && calls().length === before + 4, "two displays answer", function () {
      const lines = calls().slice(before)
      check("each display has a command of its own, at the same time", lines.slice(0, 2).every(l => l.startsWith("start")), true)
      check("a display forgotten is read afresh", lines.filter(l => l.startsWith("start")).sort(), ["start DP-5 5%-", "start HDMI-A-1 5%-"])
      missing()
    })
  }

  function missing() {
    const none = display("DP-9")
    check("a display without DDC/CI asks for more at first", none.press("up"), true)
    waiter.when(() => settled() && (unavailable["DP-9"] || 0) === 1, "a display without DDC/CI says so", function () {
      const before = calls("DP-9").length
      check("a held key stops at once", none.press("up"), false)
      check("and says so again", unavailable["DP-9"], 2)
      check("starting nothing", calls("DP-9").length, before)
      check("its level stays unknown", none.level, -1)
      flaky()
    })
  }

  // A display with DDC/CI whose commands fail now and then.
  property var shaky

  function flaky() {
    shaky = display("DP-8", 50)
    waiter.when(() => level("DP-8") === 50, "the flaky display's level is written", function () {
      shaky.press("up")
      waiter.when(() => !shaky.busy && (shown["DP-8"] || []).length === 1, "it answers", function () {
        write.run("DP-8.fails", 1)
        waiter.when(() => level("DP-8.fails") === 1, "its next command will fail", function () {
          shaky.press("up")
          waiter.when(() => !shaky.busy && level("DP-8.fails") === 0, "one command fails", function () {
            check("one failure of a display that answered says nothing", unavailable["DP-8"] || 0, 0)
            const seen = shown["DP-8"].length
            check("and keeps no key off", shaky.press("up"), true)
            check("the next press reads it afresh", [shaky.busy, shaky.level], [true, -1])
            waiter.when(() => !shaky.busy && shown["DP-8"].length === seen + 1, "it answers again", function () {
              check("from what it says", shown["DP-8"][seen], 60)
              write.run("DP-8.fails", 2)
              waiter.when(() => level("DP-8.fails") === 2, "its next two commands will fail", function () {
                shaky.press("up")
                waiter.when(() => !shaky.busy && level("DP-8.fails") === 1, "a set fails", function () {
                  shaky.press("up")
                  waiter.when(() => !shaky.busy && level("DP-8.fails") === 0, "the reading after it fails too", function () {
                    check("two failures in a row say so", unavailable["DP-8"] || 0, 1)
                    check("and keep the keys off a moment", shaky.press("up"), false)
                    slowRead()
                  })
                })
              })
            })
          })
        })
      })
    })
  }

  // A display whose first reading takes a second, with a key held through
  // it: twenty presses in the meantime.
  property var slow

  function slowRead() {
    write.run("DP-6.slow", 1)
    slow = display("DP-6", 30)
    waiter.when(() => level("DP-6") === 30 && level("DP-6.slow") === 1, "the slow display's level is written", function () {
      for (let i = 0; i < 20; i++) slow.press("up")
      check("presses while it is read are kept, four at most", slow.pending.length, 4)
      waiter.when(() => !slow.busy && level("DP-6") === 55, "the reading and the four steps are set", function () {
        check("the OSD shows the reading and four steps, not twenty", (shown["DP-6"] || []).slice(-1)[0], 55)
        hung()
      })
    })
  }

  // A display that answered, then hangs: its command is stopped at the
  // limit, a second here, and the next press reads it afresh.
  property var stuck

  // Whether the hung command's child, its stand-in for ddcutil, is still
  // there a second after the command ended: "gone" or "alive".
  property string childSays: ""
  Process {
    id: childLook
    command: ["sh", "-c", "for i in 1 2 3 4 5 6 7 8 9 10; do kill -0 \"$(cat \"$HOME/ddc-child\")\" 2>/dev/null || { echo gone; exit 0; }; sleep 0.1; done; echo alive"]
    stdout: StdioCollector {
      onStreamFinished: test.childSays = String(text).trim()
    }
  }

  function hung() {
    stuck = display("DP-7", 50)
    stuck.limit = 1000
    waiter.when(() => level("DP-7") === 50, "the third display's level is written", function () {
      stuck.press("up")
      waiter.when(() => !stuck.busy && (shown["DP-7"] || []).length === 1, "it answers", function () {
        write.run("DP-7", "hang")
        waiter.when(() => isNaN(level("DP-7")), "it hangs from now on", function () {
          stuck.press("up")
          check("a press while it hangs starts a command", stuck.busy, true)
          waiter.when(() => !stuck.busy, "the hung command is ended at the limit", function () {
            check("a display that answered before says nothing of it", unavailable["DP-7"] || 0, 0)
            childLook.running = true
            waiter.when(() => test.childSays !== "", "the look at what it started ends", afterHung)
          })
        })
      })
    })
  }

  function afterHung() {
    check("what it started goes with it, as the helper's ddcutil does", test.childSays, "gone")
    write.run("DP-7", 40)
    waiter.when(() => level("DP-7") === 40 && (stuck.failed === 0 || Date.now() - stuck.failed >= stuck.quiet),
      "it answers again", function () {
        const before = calls("DP-7").length
        stuck.press("up")
        waiter.when(() => !stuck.busy && (shown["DP-7"] || []).slice(-1)[0] === 45, "it is read afresh", function () {
          check("the next press reads it afresh", calls("DP-7").slice(before).filter(l => l.startsWith("start")), ["start DP-7 +5%"])
          replug()
        })
      })
  }

  // A monitor replugged while its command runs, which fails as the monitor
  // goes: forget(), as Service.qml calls it at monitorremoved and
  // monitoradded, comes between the command's start and its end.
  property var replugged

  function replug() {
    write.run("DP-4.slow", 1)
    replugged = display("DP-4", 50)
    waiter.when(() => level("DP-4") === 50 && level("DP-4.slow") === 1, "the replugged display's level is written", function () {
      write.run("DP-4.fails", 1)
      waiter.when(() => level("DP-4.fails") === 1, "its next command will fail", function () {
        replugged.press("up")
        replugged.forget()
        replugged.press("up")
        check("a press after the replug waits for the command before it", [replugged.busy, replugged.pending.length], [true, 1])
        waiter.when(() => level("DP-4.fails") === 0 && !replugged.busy && (shown["DP-4"] || []).length === 1,
          "the press after the replug is read afresh", function () {
            check("the failure of the monitor that went says nothing", unavailable["DP-4"] || 0, 0)
            check("and keeps no key off", replugged.failed, 0)
            check("the new monitor's level, a step up", shown["DP-4"], [55])
            finish()
          })
      })
    })
  }
}
