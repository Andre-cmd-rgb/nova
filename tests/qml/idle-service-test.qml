// platform: wayland
// stub: bin/nova-system-lock record
// stub: bin/nova-screensaver record
// stub: bin/nova-caffeine record
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "lib"
import "plugins/services/idle" as Idle

// The idle service, under a headless sway that sees no input, so that its
// idle timer (Wayland's ext-idle-notify) runs out as it would with nobody at
// the computer. Unused, it goes straight to the lock: one timer, the lock's,
// and nova-system-lock is the one command it runs, at idle.lock, with
// nothing before it. The shell.json here is one from before the screensaver
// left, with idle.screensaver at a second: the service reads nothing of it,
// and the stand-in nova-screensaver is never asked for. An app keeping the
// screen awake (the idle-inhibitors file nova-sessiond writes for the
// portal's Inhibit and org.freedesktop.ScreenSaver) holds the timer off;
// let go, the lock comes idle.lock seconds later. What the lock does after
// (the screens off after idle.screenOff or idle.screenOffOnBattery) is
// tests/qml/lock-screen-off-test.qml's.
ShellRoot {
  id: test

  property var service: null
  property Item stage: Item {}
  // An older shell.json's idle: the screensaver's second, and the lock at two.
  property var config: ({ idle: { screensaver: 1, lock: 2, screenOff: 300, screenOffOnBattery: 60 } })
  property QtObject fakeShell: QtObject {
    property var shellConfig: test.config
  }
  readonly property string inhibitors: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/idle-inhibitors"

  Component {
    id: maker
    Idle.Service { shell: test.fakeShell }
  }

  Waiter { id: waiter }

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  // The commands the service ran, a line each.
  FileView { id: calls; path: Quickshell.env("HOME") + "/stub-calls"; blockAllReads: true; printErrors: false }
  function ran() {
    calls.reload()
    return String(calls.text() || "").split("\n").filter(line => line !== "")
  }

  // The service's idle timers: the IdleMonitors among what it holds.
  function monitors() {
    return service.data.filter(part => part && part.isIdle !== undefined && part.respectInhibitors !== undefined)
  }

  // An app holds the screen awake as the service starts.
  Process {
    id: prepare
    running: true
    command: ["sh", "-c", "mkdir -p \"$XDG_RUNTIME_DIR/nova\" && printf 'Films\\tPlaying video\\n' >\"$XDG_RUNTIME_DIR/nova/idle-inhibitors\""]
    onExited: {
      test.service = maker.createObject(test.stage)
      waiter.when(() => test.service.switchRead && test.service.inhibitors.length === 1,
        "the service reads the switch and the app holding the screen awake", test.held)
    }
  }

  function held() {
    const all = monitors()
    check(all.length === 1 && all[0].timeout === 2,
      "one idle timer, the lock's, at idle.lock; none at the old idle.screensaver: " + JSON.stringify(all.map(m => m.timeout)))
    check(JSON.stringify(service.inhibitors) === JSON.stringify(["Films: Playing video"]) && !service.minding,
      "an app keeping the screen awake is read, and the service does not mind the absence")
    waiter.stays(() => !monitors()[0].enabled && ran().length === 0,
      "  so its timer stays off, and nothing runs", letGo)
  }

  // The app lets go: the timer starts, and the lock comes at its end.
  property double armedAt: 0
  Process {
    id: release
    command: ["rm", "-f", test.inhibitors]
  }

  function letGo() {
    release.running = true
    waiter.when(() => monitors()[0].enabled, "the timer starts once the app lets go", () => {
      armedAt = Date.now()
      check(service.minding, "the app let go, the service minds the absence again, and its timer runs")
      waiter.seconds = 6
      waiter.when(() => ran().length > 0, "the lock, idle.lock seconds unused", locked)
    })
  }

  function locked() {
    const took = Date.now() - armedAt
    check(took >= 1900 && took < 4000, "unused, the lock comes at idle.lock, two seconds: " + took + " ms")
    check(JSON.stringify(ran()) === JSON.stringify(["nova-system-lock"]),
      "and it is the first and only command: nothing before it: " + JSON.stringify(ran()))
    check(monitors()[0].isIdle, "  the timer says idle")
    waiter.seconds = 3
    waiter.stays(() => JSON.stringify(ran()) === JSON.stringify(["nova-system-lock"]), "  and nothing runs after it", finish)
  }
}
