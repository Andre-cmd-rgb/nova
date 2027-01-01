// platform: wayland
// stub: bin/hyprctl record
// stub: bin/busctl record
// stub: bin/nova-automount record
// stub: bin/nova-system-wake record
// stub: bin/nova-brightness-display record
// stub: bin/nova-brightness-keyboard record
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/lock" as Lock
import "lib"

// A finger on the lock screen, through PAM rules that speak as pam_fprintd
// does: a word as the reader listens, an error at a finger it does not know.
// Each start of them adds a line to $HOME/starts.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  property var service: null
  property Item stage: Item {}

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }
  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  Waiter {
    id: waiter
    seconds: 5
  }

  Component {
    id: maker
    Lock.Service {}
  }

  Process {
    id: sh
    property var after: null
    function run(script, then) {
      after = then
      command = ["sh", "-c", script]
      running = true
    }
    onExited: after()
  }

  readonly property string starting: `auth optional pam_exec.so quiet ${home}/start\n`
  readonly property string listening: "auth optional pam_echo.so Place your finger on the reader\n"
  readonly property string unknown: `auth optional pam_exec.so [${home}/Failed to match fingerprint]\n`
  readonly property string waiting: "auth optional pam_exec.so quiet /bin/sleep 5\n"
  function rules(text, then) { sh.run(`printf '%s' '${text}' >"$HOME/pam/nova-lock-fingerprint"; : >"$HOME/starts"`, then) }

  FileView {
    id: starts
    path: test.home + "/starts"
    blockAllReads: true
    printErrors: false
  }
  function started() {
    starts.reload()
    return starts.text().length / 2
  }

  Component.onCompleted: Qt.callLater(() => {
    sh.run(`printf '#!/bin/sh\\necho false\\n' >"$(command -v hyprctl)"
      mkdir "$HOME/pam"
      printf '#!/bin/sh\\necho x >>"%s/starts"\\n' "$HOME" >"$HOME/start"
      printf '#!/bin/sh\\nexit 1\\n' >"$HOME/Failed to match fingerprint"
      chmod +x "$HOME/start" "$HOME/Failed to match fingerprint"`, () => rules(starting + "auth required pam_deny.so\n", () => {
        service = maker.createObject(stage, { pamFolder: home + "/pam" })
        waiter.when(() => service.sessionOpen, "the session is open", none)
      }))
  })

  function locked(then) {
    service.lock()
    waiter.when(() => service.secure, "the lock is secure", then)
  }

  function none() {
    locked(() => waiter.when(() => started() === 1, "the reader is asked for", () => {
      waiter.stays(() => started() === 1 && !service.finger.listening && service.password.failure === "",
        "with no reader it is asked for once, and nothing is said", () => {
          service.stir()
          waiter.stays(() => started() === 1, "a key does not ask again", comesBack)
        })
    }))
  }

  // The computer wakes and the reader with it, a little later.
  function comesBack() {
    service.finger.woke()
    waiter.when(() => started() >= 3, "after a wake the reader is waited for", () => {
      rules(starting + listening + waiting + "auth required pam_deny.so\n", () => {
        waiter.when(() => service.finger.listening, "once it listens, its mark shows", () => {
          check(service.password.failure === "", "and nothing else is said")
          reset(mistaken)
        })
      })
    })
  }

  function reset(then) {
    service.unlock()
    waiter.when(() => service.sessionOpen, "the lock opens", then)
  }

  function mistaken() {
    rules(starting + listening + unknown + waiting + "auth required pam_deny.so\n", () => {
      service.lock()
      service.darkened = true
      waiter.when(() => service.password.failure !== "", "a wrong finger is noticed", () => {
        check(service.password.failure === "Fingerprint not recognized. Try again, or use the password." && service.locked, "a finger it does not know opens nothing, and is said")
        check(!service.darkened, "and lights the screens to say so")
        reset(tooMany)
      })
    })
  }

  function tooMany() {
    rules(starting + listening + "auth [default=die] pam_debug.so auth=maxtries\n", () => locked(() => {
      waiter.when(() => service.password.failure === "Too many tries. Use the password.", "after too many, the password is asked for", () => {
        check(!service.finger.listening, "the finger's mark goes")
        service.stir()
        service.finger.woke()
        waiter.stays(() => started() === 1, "and no finger is read again, a wake or not", () => reset(opened))
      })
    }))
  }

  function opened() {
    rules(starting + listening + "auth required pam_permit.so\n", () => {
      service.lock()
      waiter.when(() => started() === 1 && service.sessionOpen, "the right finger opens the lock, in a new lock again", () => {
        check(true, "the right finger opens the lock, in a new lock again")
        asleep()
      })
    })
  }

  // The power button has the reader in it, and puts the computer to sleep.
  function asleep() {
    service.lockForSleep()
    waiter.when(() => service.secure, "the lock is secure", () => {
      waiter.stays(() => service.locked && !service.leaving && started() === 1, "before a sleep a finger opens nothing", () => {
        service.finger.woke()
        waiter.when(() => service.sessionOpen, "after it, it does", finish)
      })
    })
  }
}
