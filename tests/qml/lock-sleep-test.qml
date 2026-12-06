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

// The lock just before a sleep (lockBeforeSleep: `nova-shell lock now` from
// the lid's binding, `lock sleep` from nova-system-sleep-lock), and an
// ordinary one, on a headless sway with one screen, and the fingerprint
// reader's tries after a wake:
//
//   - the screens settled (none come or gone for the 500 ms a lock waits
//     for them): the compositor is asked at once, and the lock is secure;
//     an ordinary lock (Super+Ctrl+L, the idle lock) the same;
//   - a screen just come or gone (a dock unplugged as the lid shuts): it
//     waits for them as any lock does, and asks after;
//   - a lock waiting for them: cut short by one before a sleep where they
//     have settled since, not where one has just moved;
//   - after a wake, a reader that fails at once (gone from the bus, coming
//     back) is tried again within a second, 250 ms first, and those
//     failures count for nothing after the wake's seconds: the first quick
//     failure after them waits 500 ms, as ever, not 30 s; a try waiting its
//     turn starts at the wake.
//
// A screen's coming or going is the service's own screensMoved(), which
// Quickshell's screens changing calls (lock-screens-test.qml moves real
// ones), and the wake's seconds its Timer, stopped here for their end. The
// boot's first unlock is marked done and the stranded-lock helper says
// none was left, so the service starts with the session open. What it runs
// as it locks and unlocks (logind's hint, the screens' wake) are stubs.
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

  // The lock let go, and the compositor's with it.
  function unlocked() {
    return !service.locked && !service.compositorLock.locked && !service.compositorLock.secure
  }

  // Unlocked once the lock is up: the compositor is let go of a lock it
  // has made secure, never of one still on its way.
  function unlockThen(next) {
    waiter.when(() => service.compositorLock.secure, "the lock is secure", () => {
      test.service.unlock()
      waiter.when(test.unlocked, "unlocked", next)
    })
  }

  Process {
    id: prepare
    command: ["sh", "-c", "mkdir -p \"$XDG_RUNTIME_DIR/nova\" && echo 1 >\"$XDG_RUNTIME_DIR/nova/unlocked-once\" && echo 1 >\"$HOME/stranded\""]
    onExited: {
      test.service = maker.createObject(test.stage)
      waiter.when(() => test.service.sessionOpen && (Quickshell.screens || []).length === 1 && test.service.screensUp() === 1
        && !test.service.screensQuiet.running,
        "the service starts with the session open, on one screen", test.settled)
    }
  }

  function settled() {
    // The lock's PAM file, which a lock needs, as if found.
    service.passwordState.pamReady = true
    check(service.screensSettled(), "one screen up, none come or gone since the start: settled")
    check(service.lockBeforeSleep(), "a lock before a sleep is taken")
    check(service.compositorLock.locked && !service.waiting && !service.settleTimer.running,
      "and the compositor is asked at once, with no wait for the screens")
    unlockThen(moved)
  }

  property double asked: 0
  function moved() {
    service.screensMoved()
    check(!service.screensSettled(), "a screen come or gone just now: not settled")
    service.lockBeforeSleep()
    check(!service.compositorLock.locked && service.waiting && service.settleTimer.running,
      "a lock before a sleep just after the screens moved waits for them, as any lock does")
    asked = Date.now()
    waiter.when(() => service.compositorLock.locked, "the compositor is asked once they have settled", () => {
      test.check(Date.now() - test.asked >= 400, "after the wait")
      test.unlockThen(test.cutShort)
    })
  }

  function cutShort() {
    service.lockSession(false)
    check(service.compositorLock.locked && !service.waiting && !service.settleTimer.running,
      "an ordinary lock on settled screens asks the compositor at once")
    unlockThen(waitCutShort)
  }

  function waitCutShort() {
    service.screensMoved()
    service.lockSession(false)
    check(service.settleTimer.running && !service.compositorLock.locked,
      "an ordinary lock just after the screens moved waits for them")
    service.screensQuiet.stop()
    service.lockBeforeSleep()
    check(!service.settleTimer.running && service.compositorLock.locked,
      "a lock before a sleep cuts that wait short, the screens settled")
    unlockThen(() => {
      test.service.screensMoved()
      test.service.lockSession(false)
      test.service.lockBeforeSleep()
      test.check(test.service.settleTimer.running && !test.service.compositorLock.locked,
        "and not where a screen has just come or gone")
      test.unlockThen(test.fingerprintTries)
    })
  }

  function fingerprintTries() {
    const f = service.fingerprintState
    const rescan = service.fingerprintRescan
    // A finger enrolled and a lock wanted, so failures are tried again; the
    // compositor's lock not taken, so no try reaches PAM.
    f.enrolled = true
    service.wanted = true
    f.woke()
    check(f.afterWake.running, "a wake starts the wake's seconds")
    const waits = []
    for (let i = 0; i < 5; i++) {
      f.startedAt = Date.now()
      f.scanAgain()
      waits.push(rescan.interval)
    }
    check(JSON.stringify(waits) === "[250,500,1000,1000,1000]",
      "after a wake, a reader that fails at once is tried again within a second: " + JSON.stringify(waits))
    check(f.quickFailures === 0, "and those failures count for nothing after the wake's seconds")
    f.afterWake.stop()
    f.startedAt = Date.now()
    f.scanAgain()
    check(rescan.interval === 500 && f.quickFailures === 1,
      "the first quick failure after them waits 500 ms, as ever, not 30 s: " + rescan.interval)
    rescan.interval = 30000
    rescan.restart()
    f.woke()
    check(!rescan.running, "a try waiting its turn starts at the wake")
    f.stop()
    service.wanted = false
    finish()
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(() => { prepare.running = true })
}
