// platform: wayland
// stub: bin/nova-hyprland-session-lock-stranded stranded
// stub: bin/nova-automount record
// stub: bin/fprintd-list record
// stub: bin/busctl record
// stub: bin/nova-system-wake record
// stub: bin/nova-brightness-keyboard record
// stub: bin/nova-brightness-display record
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/lock" as Lock
import "lib"

// The lock before a sleep against screens that really come and go: sway's
// headless outputs, made (create_output) and unplugged as a dock's
// displays are, not the service told so by hand (lock-sleep-test.qml):
//
//   - an output made: the screens are not settled, and a lock before a
//     sleep waits for them as any lock does, then is secure on both;
//   - the screens quiet again, an output unplugged (a dock pulled as the
//     lid shuts): the same;
//   - a lock before a sleep asked at once, an output made and unplugged
//     under it: the lock stays secure, and the output made gets a lock
//     surface of its own (a display plugged in under the lock shows the
//     lock, never the desktop), which goes with the output;
//   - the boot's own lock with two screens up, one just made (a second
//     display found as the session starts): asked at once, with no wait
//     for the screens, and secure with a lock surface on each.
//
// Each output made here is unplugged before the end, so the tests after
// find sway's one screen as they did.
ShellRoot {
  id: test

  property var service: null
  property Item stage: Item {}

  Component {
    id: maker
    Lock.Service {}
  }

  Waiter {
    id: waiter
    seconds: 5
  }

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  function screens() { return (Quickshell.screens || []).length }
  // The output made here.
  function made() {
    const list = Quickshell.screens || []
    for (let i = 0; i < list.length; i++) if (list[i].name !== "HEADLESS-1") return list[i].name
    return ""
  }
  // Every screen's name, sorted, as coveredScreens() has them.
  function names() {
    return (Quickshell.screens || []).map(s => String(s.name || "")).filter(n => n !== "").sort()
  }
  function same(one, other) { return JSON.stringify(one) === JSON.stringify(other) }
  function unlocked() {
    return !service.locked && !service.compositorLock.locked && !service.compositorLock.secure
  }

  // swaymsg <args>, then <then>.
  Process {
    id: sway
    property var after: null
    function run(args, then) {
      after = then
      command = ["sh", "-c", "exec swaymsg " + args + " >/dev/null"]
      running = true
    }
    onExited: function(code) {
      if (code !== 0) {
        test.check(false, "swaymsg " + command[2] + " exited " + code)
        test.finish()
        return
      }
      after()
    }
  }

  Process {
    id: prepare
    command: ["sh", "-c", "mkdir -p \"$XDG_RUNTIME_DIR/nova\" && echo 1 >\"$XDG_RUNTIME_DIR/nova/unlocked-once\" && echo 1 >\"$HOME/stranded\""]
    onExited: {
      test.service = maker.createObject(test.stage)
      waiter.when(() => test.service.sessionOpen && test.screens() === 1 && test.service.screensUp() === 1
        && !test.service.screensQuiet.running,
        "the service starts with the session open, on sway's one screen", test.add)
    }
  }

  // A lock before a sleep just after the screens moved: it waits for them,
  // then is secure, and is let go; then <next>.
  function waitsThen(what, next) {
    check(!service.screensSettled(), what + ": not settled")
    service.lockBeforeSleep()
    check(!service.compositorLock.locked && service.waiting && service.settleTimer.running,
      what + ": a lock before a sleep waits for the screens")
    waiter.when(() => test.service.compositorLock.secure, what + ": secure after the wait", () => {
      test.service.unlock()
      waiter.when(test.unlocked, "unlocked", next)
    })
  }

  function add() {
    service.passwordState.pamReady = true
    check(service.screensSettled(), "one screen, quiet: settled")
    sway.run("create_output", () => waiter.when(() => test.screens() === 2 && test.service.screensUp() === 2,
      "the output made comes up", () => test.waitsThen("an output made", test.remove)))
  }

  function remove() {
    waiter.when(() => !service.screensQuiet.running, "the screens quiet again", () => {
      test.check(test.service.screensSettled(), "two screens, quiet: settled")
      sway.run("output " + test.made() + " unplug", () => waiter.when(() => test.screens() === 1,
        "the output goes", () => test.waitsThen("an output unplugged", test.underLock)))
    })
  }

  function underLock() {
    waiter.when(() => !service.screensQuiet.running, "the screens quiet again", () => {
      test.service.lockBeforeSleep()
      test.check(test.service.compositorLock.locked && !test.service.waiting, "settled, a lock before a sleep asks at once")
      waiter.when(() => test.same(test.service.coveredScreens(), ["HEADLESS-1"]), "the lock covers sway's one screen",
        () => sway.run("create_output", test.madeUnderLock))
    })
  }

  // An output made under the lock: the lock stays secure, and the output
  // gets a lock surface of its own, which goes when it is unplugged.
  function madeUnderLock() {
    waiter.when(() => test.screens() === 2 && test.service.compositorLock.secure, "an output made under it, the lock secure", () => {
      const made = test.made()
      waiter.when(() => test.same(test.service.coveredScreens(), test.names()),
        "the output made under the lock has a lock surface of its own, as every screen does", () => {
          test.check(made !== "" && test.service.coveredScreens().indexOf(made) >= 0, "the lock covers " + made)
          sway.run("output " + made + " unplug", () => waiter.when(() => test.screens() === 1,
            "the output goes under the lock", () => {
              test.check(test.service.compositorLock.secure && test.service.locked,
                "an output made and unplugged under the lock: still secure")
              waiter.when(() => test.same(test.service.coveredScreens(), ["HEADLESS-1"]), "its lock surface goes with it", () => {
                test.service.unlock()
                waiter.when(() => test.unlocked() && test.service.coveredScreens().length === 0,
                  "unlocked, and no lock surface left", test.bootOnTwo)
              })
            }))
        })
    })
  }

  // The boot's lock on two screens, the second just come up: every screen
  // the compositor has is up, so it is asked at once; secure only with a
  // lock surface on each (ext-session-lock: the compositor says the lock is
  // secure once every output shows it).
  function bootOnTwo() {
    sway.run("create_output", () => waiter.when(() => test.screens() === 2 && test.service.screensUp() === 2,
      "a second output comes up", () => {
      test.check(!test.service.screensSettled(), "just come: not settled")
      test.service.lockSession(true)
      test.check(test.service.compositorLock.locked && !test.service.waiting && !test.service.settleTimer.running,
        "the boot's lock with both screens up asks the compositor at once")
      waiter.when(() => test.service.compositorLock.secure && test.same(test.service.coveredScreens(), test.names()),
        "and is secure, a lock surface on each of the two", () => {
        const made = test.made()
        test.service.unlock()
        waiter.when(test.unlocked, "unlocked", () => sway.run("output " + made + " unplug",
          () => waiter.when(() => test.screens() === 1, "the output goes", test.finish)))
      })
    }))
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(() => { prepare.running = true })
}
