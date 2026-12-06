// platform: wayland
// stub: bin/nova-hyprland-session-lock-stranded stranded
// stub: bin/nova-automount record
// stub: bin/fprintd-list record
// stub: bin/nova-brightness-display record
// stub: bin/nova-brightness-keyboard record
// stub: bin/nova-system-wake record
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/lock" as Lock

// How long the screens stay on under the lock after the last key: by the
// power source, shell.json's idle.screenOff plugged in and
// idle.screenOffOnBattery on battery (five minutes and one, where it has
// none; 0 is never), for every lock alike. It once was 5 s, whatever the
// source. The lock is wanted here without the compositor's (there is no PAM
// file to open one with), which is all its time to dark goes by: a key's
// wake starts it, and once it runs out the screens are turned off, by
// nova-brightness-display, a stub that notes it. The times are the behaviour,
// so each is measured from the moment it starts to the moment the screens go
// off, and what must not happen is read from the timer itself. Plugged in or
// out under a lit lock, the new time counts from then; dark, the screens stay
// dark. A password being checked keeps them on, and the time starts again.
// A wake the panel's pass has just made (the lid opening) runs the waker
// without that pass; a key's runs it with it.
// The boot's first unlock is marked done, so nothing locks by itself.
ShellRoot {
  id: test

  property var service: null
  property Item stage: Item {}
  // shell.json's idle, as the plugin services hand the lock the shell: three
  // seconds plugged in and one on battery, to keep the test short.
  property var config: ({ idle: { screenOff: 3, screenOffOnBattery: 1 } })
  property QtObject fakeShell: QtObject {
    property var shellConfig: test.config
  }

  Component {
    id: maker
    Lock.Service { shell: test.fakeShell }
  }

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  FileView { id: calls; path: Quickshell.env("HOME") + "/stub-calls"; blockAllReads: true; printErrors: false }
  // How many times the screens were turned off.
  function blanks() {
    calls.reload()
    return String(calls.text() || "").split("\n").filter(line => line === "nova-brightness-display off").length
  }

  // Waits for <done> to hold, then calls <then>; fails <what> after 6 s.
  function when(done, then, what) {
    waiter.done = done
    waiter.then = then
    waiter.what = what
    waiter.left = 120
    waiter.start()
  }

  Timer {
    id: waiter
    property var done: null
    property var then: null
    property string what: ""
    property int left: 0
    interval: 50
    repeat: true
    onTriggered: {
      if (done()) {
        stop()
        then()
      } else if (--left <= 0) {
        stop()
        test.check(false, what)
        test.finish()
      }
    }
  }

  // <ms> since <from>, within a second and a half late at most.
  function about(from, ms) {
    const took = Date.now() - from
    return took >= ms - 100 && took < ms + 1500
  }

  Process {
    id: prepare
    command: ["sh", "-c", "mkdir -p \"$XDG_RUNTIME_DIR/nova\" && echo 1 >\"$XDG_RUNTIME_DIR/nova/unlocked-once\" && echo 1 >\"$HOME/stranded\""]
    onExited: {
      test.service = maker.createObject(test.stage)
      test.defaults()
    }
  }

  function defaults() {
    const given = [service.screenOffAfter]
    config = {}
    service.onBattery = true
    given.push(service.screenOffAfter)
    service.onBattery = false
    given.push(service.screenOffAfter)
    check(JSON.stringify(given) === JSON.stringify([3000, 60000, 300000]),
      "shell.json's time plugged in; without one, a minute on battery and five plugged in: " + JSON.stringify(given))
    // An older shell.json, with the screensaver's time in it: the same.
    config = { idle: { screensaver: 180, lock: 300 } }
    const older = [service.screenOffAfter]
    service.onBattery = true
    older.push(service.screenOffAfter)
    service.onBattery = false
    check(JSON.stringify(older) === JSON.stringify([300000, 60000]),
      "  and the same from a shell.json that still has the screensaver's time: " + JSON.stringify(older))
    config = { idle: { screenOff: 3, screenOffOnBattery: 1 } }
    pluggedIn()
  }

  // A key under the lock, plugged in: off three seconds later.
  function pluggedIn() {
    service.wanted = true
    const from = Date.now()
    service.wake()
    when(() => blanks() === 1, () => {
      check(about(from, 3000) && service.darkened, "locked and plugged in, the screens are off three seconds after the last key")
      // Unplugged while dark: nothing is timed, and they stay dark.
      service.onBattery = true
      check(!service.blankTimer.running && service.darkened, "unplugged under a dark lock, the screens stay dark")
      onBattery()
    }, "the screens off plugged in")
  }

  function onBattery() {
    const from = Date.now()
    service.wake()
    check(!service.darkened, "on battery, a key lights them")
    when(() => blanks() === 2, () => {
      check(about(from, 1000), "  and they are off a second after it")
      unplugLit()
    }, "the screens off on battery")
  }

  // Plugged in, a key, and unplugged a second later: the battery's time
  // counts from the unplug, not the plugged-in time from the key.
  function unplugLit() {
    service.onBattery = false
    const key = Date.now()
    service.wake()
    when(() => Date.now() - key >= 1000, () => {
      check(blanks() === 2, "plugged in, on a second after the key")
      const unplugged = Date.now()
      service.onBattery = true
      when(() => blanks() === 3, () => {
        check(about(unplugged, 1000) && Date.now() - key < 3000,
          "unplugged under a lit lock, they are off a second after the unplug, before the plugged-in time was up")
        never()
      }, "the screens off after the unplug")
    }, "a second after the key")
  }

  // Never, plugged in: nothing turns them off; on battery the time comes back.
  function never() {
    config = { idle: { screenOff: 0, screenOffOnBattery: 1 } }
    service.onBattery = false
    service.wake()
    check(!service.blankTimer.running && !service.darkened, "plugged in, set to never, nothing turns the screens off")
    const unplugged = Date.now()
    service.onBattery = true
    when(() => blanks() === 4, () => {
      check(about(unplugged, 1000), "  and unplugged, they are off a second later")
      checking()
    }, "the screens off after never")
  }

  // The time runs out while a password is being checked: the screens stay
  // on, and the time starts again, so they still go off should the check
  // end with no key after it, a full time after its end.
  function checking() {
    service.onBattery = false
    config = { idle: { screenOff: 1, screenOffOnBattery: 1 } }
    service.password.checking = true
    const from = Date.now()
    service.wake()
    when(() => Date.now() - from >= 1400, () => {
      check(blanks() === 4 && service.blankTimer.running,
        "the time run out while a password is checked: the screens stay on, and the time starts again")
      const ended = Date.now()
      service.password.checking = false
      when(() => blanks() === 5, () => {
        check(about(ended, 1000), "  and they are off a full time after the check ends")
        litWake()
      }, "the screens off after the check")
    }, "a password checked")
  }

  // The lines of the screens' waker run with <args>: "" for a key's wake,
  // "lit" for one the panel's pass has just made.
  function wakers(args) {
    calls.reload()
    const line = args === "" ? "nova-system-wake" : "nova-system-wake " + args
    return String(calls.text() || "").split("\n").filter(each => each === line).length
  }

  // The lid opening (nova caffeine open), or the panel back for a monitor
  // gone (nova-hyprland-monitor-clamshell), tells the lock to wake just
  // after the panel's pass: the waker leaves that pass out (nova-system-wake
  // lit), so one lid opening decides the panel once. A key's wake runs it.
  Process {
    id: lockWake
    command: ["qs", "ipc", "--pid", String(Quickshell.processId), "call", "lock", "wake"]
  }

  function litWake() {
    const keys = wakers("")
    service.wanted = true
    service.darkened = true
    // As nova caffeine open and the clamshell's pass ask: `nova-shell lock
    // wake`, through the shell's IPC.
    lockWake.running = true
    when(() => wakers("lit") === 1, () => {
      check(wakers("") === keys, "the lid's wake runs the waker without the panel's pass (nova-system-wake lit)")
      service.darkened = true
      service.wake()
      when(() => wakers("") === keys + 1, () => {
        check(wakers("lit") === 1, "  and a key's wake runs it with the pass")
        letGo()
      }, "a key's wake runs nova-system-wake")
    }, "the lid's wake runs nova-system-wake lit")
  }

  // The lock let go, as an unlock does: the time to dark ends with it.
  function letGo() {
    service.wake()
    check(service.blankTimer.running, "a key under the lock starts the time to dark")
    service.release()
    check(!service.blankTimer.running && !service.wanted, "  and the lock let go stops it")
    finish()
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(() => { prepare.running = true })
}
