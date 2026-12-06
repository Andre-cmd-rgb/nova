// platform: wayland
// stub: bin/nova-hyprland-session-lock-stranded stranded
// stub: bin/nova-automount record
// stub: bin/fprintd-list fprintd-list
// stub: bin/busctl record
// stub: bin/nova-system-wake record
// stub: bin/nova-brightness-keyboard record
// stub: bin/nova-brightness-display record
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import "plugins/lock" as Lock
import "lib"

// What the lock keeps of fprintd, and what it leaves be before a sleep, on a
// headless sway with one screen:
//
//   - whether a finger is enrolled is asked once the boot's first unlock is
//     done, and kept: a lock with one known asks nothing;
//   - fprintd unable to say (no reader on the bus: one slow to come back
//     after a wake, plugged in again): the finger known is kept, and the
//     reader tried again, as ever;
//   - a finger removed since (the cache stale) shows as the reader failing
//     at once: fprintd is asked again, once in the lock, and the scans stop;
//   - one enrolled since, while none is known, is asked about at the next
//     lock, and Settings adding or removing one has it asked at once;
//   - a lock before a sleep (`lock sleep`, `lock now`) asks fprintd nothing
//     and starts no scan, and one already up (the idle lock, Super+Ctrl+L)
//     ends the scan under way; the scan starts at the wake (nova-sessiond's
//     stamp, as Commons/Wake.qml reads it), or after the hold's limit with
//     no wake (the lid shut on a lock, plugged in, no sleep);
//   - a reader failing at once in the seconds after a wake is coming back,
//     not a finger gone: fprintd is asked nothing then;
//   - the token nova-system-sleep-lock gives (`lock sleep <token>`) is
//     written to $XDG_RUNTIME_DIR/nova/lock-secure once the lock is secure,
//     at once where it is already, and emptied before the unlock lets go of
//     the compositor; a bad token, or no PAM file, is turned down;
//   - an unlock wakes the screens (nova-system-wake) only where the lock
//     turned them off.
//
// fprintd-list is a stub (tests/qml/stubs/fprintd-list), its answer
// $HOME/enrolled (0 a finger, 1 none, 2 no reader), asked by the service's
// own command; each ask is counted as it starts. The fingerprint PAM file
// is the test's own, in $HOME/pam (fingerprintPamDirectory), never the
// machine's, which CI has none of: it is pam_deny, so a scan fails at once,
// as a reader with no finger left does.
ShellRoot {
  id: test

  property var service: null
  property Item stage: Item {}
  readonly property string runtime: Quickshell.env("XDG_RUNTIME_DIR") + "/nova"

  Component {
    id: maker
    Lock.Service {}
  }

  Waiter {
    id: waiter
    seconds: 6
  }

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  // fprintd asked, and the scans started, each counted as it starts.
  property int asks: 0
  property int scans: 0
  property int asksAtSecure: -1
  property bool readingAtSecure: false
  Connections {
    target: test.service ? test.service.fingerprintEnrolment : null
    function onRunningChanged() { if (test.service.fingerprintEnrolment.running) test.asks++ }
  }
  Connections {
    target: test.service ? test.service.fingerprintState : null
    function onReadingChanged() { if (test.service.fingerprintState.reading) test.scans++ }
  }
  // As the lock turns secure, after the service's own handler.
  Connections {
    target: test.service ? test.service.compositorLock : null
    function onSecureStateChanged() {
      if (!test.service.compositorLock.secure) return
      test.asksAtSecure = test.asks
      test.readingAtSecure = test.service.fingerprintState.reading
    }
  }

  FileView {
    id: calls
    path: Quickshell.env("HOME") + "/stub-calls"
    blockAllReads: true
    printErrors: false
  }
  function wakes() {
    calls.reload()
    return String(calls.text() || "").split("\n").filter(l => l.split(" ")[0] === "nova-system-wake").length
  }

  FileView {
    id: secureFile
    path: test.runtime + "/lock-secure"
    blockAllReads: true
    printErrors: false
  }
  function secureText() {
    secureFile.reload()
    return String(secureFile.text() || "").trim()
  }

  // A shell command, then <then>.
  Process {
    id: shell
    property var after: null
    function run(script, then) {
      after = then
      command = ["sh", "-c", script]
      running = true
    }
    onExited: after()
  }

  function enrolled(answer, then) {
    shell.run("echo " + answer + " >\"$HOME/enrolled\"", then)
  }

  function unlocked() {
    return !service.locked && !service.compositorLock.locked && !service.compositorLock.secure
  }

  function unlockThen(next) {
    waiter.when(() => service.compositorLock.secure, "the lock is secure", () => {
      test.service.unlock()
      waiter.when(test.unlocked, "unlocked", next)
    })
  }

  function idle() { return !service.fingerprintEnrolment.running }

  Process {
    id: prepare
    command: ["sh", "-c", "mkdir -p \"$XDG_RUNTIME_DIR/nova\" && echo 1 >\"$XDG_RUNTIME_DIR/nova/unlocked-once\" && echo 1 >\"$HOME/stranded\" && echo 0 >\"$HOME/enrolled\" && mkdir \"$HOME/pam\" && echo 'auth requisite pam_deny.so' >\"$HOME/pam/nova-lock-fingerprint\""]
    onExited: {
      test.service = maker.createObject(test.stage, {
        fingerprintPamDirectory: Quickshell.env("HOME") + "/pam"
      })
      waiter.when(() => test.service.sessionOpen && test.service.screensSettled() && test.service.fingerprintState.enrolled
        && test.idle(),
        "the boot's first unlock done, fprintd is asked at the start, and says a finger is enrolled", test.readerAway)
    }
  }

  // fprintd unable to say, the reader not on the bus: a lock's reader
  // failing at once has fprintd asked, once in the lock as ever, and the
  // finger known is kept, and the reader tried again, as before the answer
  // was kept between locks.
  function readerAway() {
    service.passwordState.pamReady = true
    enrolled(2, () => {
      const f = test.service.fingerprintState
      const before = test.asks
      test.service.lockSession()
      waiter.when(() => test.asks === before + 1 && test.idle(),
        "the reader failing at once has fprintd asked, which finds no reader", () => {
        const scansBefore = test.scans
        test.check(f.enrolled, "  the finger known is kept")
        waiter.when(() => test.scans > scansBefore && f.enrolled, "  and the reader is tried again", () => {
          test.unlockThen(test.knownLock)
        })
      })
    })
  }

  // A finger known: the lock asks fprintd nothing. Removed since (stale),
  // the reader fails at once, fprintd is asked once more, and the scans end.
  function knownLock() {
    service.passwordState.pamReady = true
    enrolled(1, () => {
      const before = test.asks
      test.asksAtSecure = -1
      // Taken as the screens settle, so that for its first half second no
      // scan runs, and no failing one asks either.
      test.service.screensMoved()
      test.service.lockSession()
      waiter.stays(() => test.asks === before && test.service.waiting, "a lock with a finger known asks fprintd nothing", () => {
      waiter.when(() => test.asksAtSecure >= 0, "the lock is secure", () => {
        test.check(test.asksAtSecure === before && test.readingAtSecure,
          "  nor as it is secure, and the scan starts then")
        waiter.when(() => !test.service.fingerprintState.enrolled && test.idle(),
          "a finger removed since: the reader failing at once has fprintd asked again", () => {
          test.check(test.asks === before + 1, "  once in the lock: " + (test.asks - before))
          waiter.stays(() => !test.service.fingerprintState.reading && !test.service.fingerprintRescan.running
            && test.asks === before + 1,
            "  and the reader is left be, no finger left", () => {
            const woken = test.wakes()
            test.service.unlock()
            waiter.stays(() => test.wakes() === woken, "an unlock with the screens on starts no wake", test.newFinger)
          })
        })
      })
      })
    })
  }

  // None known: a finger enrolled since is asked about at the next lock.
  function newFinger() {
    enrolled(0, () => {
      const before = test.asks
      test.service.lockSession()
      waiter.when(() => test.service.fingerprintState.enrolled && test.idle(),
        "none known, a lock asks fprintd, and finds a finger enrolled since", () => {
        test.check(test.asks > before, "  asked at the lock")
        // Turned off by the lock, the screens are woken by the unlock.
        waiter.when(() => test.service.compositorLock.secure, "the lock is secure", () => {
          const woken = test.wakes()
          test.service.darkened = true
          test.service.unlock()
          waiter.when(() => test.wakes() === woken + 1, "an unlock where the lock turned the screens off wakes them", () => {
            waiter.when(test.unlocked, "unlocked", test.settings)
          })
        })
      })
    })
  }

  function settings() {
    waiter.when(test.idle, "fprintd's last answer in", () => {
      const before = test.asks
      Commons.BootLock.fingersChanged()
      waiter.when(() => test.asks === before + 1 && test.idle(),
        "a finger added or removed in Settings has fprintd asked at once", test.lockedThenSleep)
    })
  }

  // nova-sessiond's stamp, as it writes it on logind's PrepareForSleep(false),
  // new each time.
  function woke(at, then) {
    shell.run("printf 'woke " + at + "\\n' >\"$XDG_RUNTIME_DIR/nova/clock.new\" && mv -f \"$XDG_RUNTIME_DIR/nova/clock.new\" \"$XDG_RUNTIME_DIR/nova/clock\"", then)
  }

  // A lock already up and scanning (the idle lock, Super+Ctrl+L), then the
  // lid shut (`lock now`) or logind's PrepareForSleep (`lock sleep`): the
  // scan under way ends, and none starts, nor is fprintd asked, until the
  // wake.
  function lockedThenSleep() {
    const f = service.fingerprintState
    const rescan = service.fingerprintRescan
    const before = asks
    service.lockSession()
    // Its reader failing at once has fprintd asked, once in the lock (the
    // finger is still there): every ask after that would be the sleep's.
    waiter.when(() => test.service.compositorLock.secure && test.asks === before + 1 && test.idle()
      && (f.reading || rescan.running), "a lock up, its scan under way or waiting its turn", () => {
      const asked = test.asks
      const scansBefore = test.scans
      test.check(test.service.lockBeforeSleep() && f.held && !f.reading && !rescan.running,
        "a lock up before a sleep: its scan ends, the reader let be")
      waiter.stays(() => f.held && !f.reading && !rescan.running && test.scans === scansBefore && test.asks === asked,
        "  no scan starts, nor is fprintd asked, until the wake", () => {
        test.woke(1000, () => {
          waiter.when(() => !f.held && test.scans > scansBefore, "  the wake has the reader listened to again", () => {
            test.unlockThen(test.beforeSleep)
          })
        })
      })
    })
  }

  // Before a sleep: nothing of fprintd until the wake.
  function beforeSleep() {
    const f = service.fingerprintState
    const before = asks
    const scansBefore = scans
    asksAtSecure = -1
    check(service.lockBeforeSleep() && f.held && service.compositorLock.locked,
      "a lock before a sleep is asked of the compositor at once, the reader let be")
    waiter.when(() => test.asksAtSecure >= 0, "the lock is secure", () => {
      test.check(!test.readingAtSecure, "no scan as it is secure")
      waiter.stays(() => test.asks === before && test.scans === scansBefore && !f.reading && f.held,
        "no fprintd asked and no scan started while the computer goes to sleep", () => {
        test.woke(2000, () => {
          waiter.when(() => !f.held && test.scans > scansBefore, "the wake has the reader listened to", () => {
            test.check(f.afterWake.running, "  with the wake's quick tries")
            // The reader failing at once then is coming back (the P1's is
            // off the bus for some 0.6 s), not a finger gone.
            const scansAtWake = test.scans
            waiter.when(() => test.scans >= scansAtWake + 2, "  tried again as it fails at once", () => {
              test.check(test.asks === before && f.enrolled && f.afterWake.running,
                "  and fprintd is asked nothing in the wake's seconds: " + (test.asks - before))
              test.unlockThen(test.holdLimit)
            })
          })
        })
      })
    })
  }

  // The lid shut on a lock with no sleep after: the hold has a limit.
  function holdLimit() {
    const f = service.fingerprintState
    const scansBefore = scans
    service.lockBeforeSleep()
    f.holdLimit.interval = 300
    f.holdLimit.restart()
    waiter.when(() => test.service.compositorLock.secure, "the lock is secure", () => {
      test.check(f.held && test.scans === scansBefore, "held, no scan")
      waiter.when(() => !f.held && test.scans > scansBefore,
        "with no wake, the reader is listened to after the hold's limit", () => {
        f.holdLimit.interval = 10000
        test.service.fingerprintState.holdForSleep()
        test.service.fingerprintState.letGo()
        test.check(!f.held, "  and let go at once (`lock wake`, the lid opened)")
        test.unlockThen(test.token)
      })
    })
  }

  // nova-system-sleep-lock's token.
  function token() {
    check(service.lockFor("not a token", true) === "bad-token" && !service.locked, "a bad token is turned down")
    service.passwordState.pamReady = false
    check(service.lockFor("abc", true) === "missing-pam" && !service.locked, "without the PAM file, missing-pam")
    service.passwordState.pamReady = true
    check(service.lockFor("tok1", true) === "ok" && secureText() === "", "a lock asked for with a token: nothing written before it is secure")
    waiter.when(() => test.secureText() === "tok1", "the token written once the lock is secure", () => {
      test.check(test.service.lockFor("tok2", false) === "ok" && test.secureText() === "tok2",
        "  and at once for one asked where it is up already")
      test.service.unlock()
      // The compositor hears of the unlock once the event loop sends it.
      test.check(test.secureText() === "", "  emptied as unlock() returns, before the compositor hears of it")
      waiter.when(test.unlocked, "unlocked", () => {
        test.service.lockSession()
        waiter.when(() => test.service.compositorLock.secure, "the lock is secure", () => {
          waiter.stays(() => test.secureText() === "", "a lock asked for with no token writes none", () => {
            test.service.unlock()
            test.finish()
          })
        })
      })
    })
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(() => { prepare.running = true })
}
