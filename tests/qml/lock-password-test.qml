// platform: wayland
// stub: bin/hyprctl record
// stub: bin/busctl record
// stub: bin/nova-automount record
// stub: bin/nova-system-wake record
// warns: Cannot start
import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import "plugins/lock" as Lock
import "lib"

// The lock opened and not opened by a password, through PAM, with rules of
// the test's own in place of the computer's: $HOME/check reads the password
// and says yes to "right". The keys go to the lock screen itself.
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

  TestCase {
    id: keys
    when: false
  }

  // The rules, written by <name>, each time they change.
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
  readonly property string auth: `auth [success=done default=ignore] pam_exec.so quiet expose_authtok ${home}/check\nauth required pam_deny.so\n`
  function rules(name, text, then) { sh.run(`mkdir -p "$HOME/pam" && printf '%s' '${text}' >"$HOME/pam/${name}"`, then) }

  Component.onCompleted: Qt.callLater(() => {
    sh.run(`printf '#!/bin/sh\\necho false\\n' >"$(command -v hyprctl)"
      printf '#!/bin/sh\\n[ "$(tr -d "\\\\0")" = right ]\\n' >"$HOME/check"
      chmod +x "$HOME/check"`, () => rules("nova-lock-password", auth, () => {
        service = maker.createObject(stage, { pamFolder: home + "/pam" })
        waiter.when(() => service.sessionOpen, "the session is open", () => locked(wrong))
      }))
  })

  // The lock up, and the keys on it.
  function locked(then) {
    service.lock()
    check(service.locked && !service.sessionOpen, "asked for, the lock counts at once")
    waiter.when(() => service.surfaces.length === 1 && service.secure, "the lock is secure", () => {
      keys.parent = service.surfaces[0].contentItem
      then()
    })
  }

  function type(word) {
    for (const letter of word) keys.keyClick(letter)
    keys.keyClick(Qt.Key_Return)
  }

  function wrong() {
    type("wrong")
    const password = service.password
    check(password.checking && password.typed === "", "Return starts the check, and the field is empty")
    for (const letter of "rig") keys.keyClick(letter)
    waiter.when(() => !password.checking, "the check ends", () => {
      check(password.failure === "Wrong password" && service.locked, "a wrong password is said, and opens nothing")
      check(password.given === "", "the password is not kept")
      for (const letter of "ht") keys.keyClick(letter)
      check(password.typed === "right" && password.failure === "", "what was typed during the check is still there")
      let right = 0, took = 0
      service.leavingChanged.connect(() => { if (service.leaving) right = right || Date.now() })
      service.lockedChanged.connect(() => { if (!service.locked) took = took || Date.now() - right })
      keys.keyClick(Qt.Key_Return)
      waiter.when(() => service.sessionOpen, "the right password opens the lock", () => {
        check(took > 0 && took < 250, `the right password opens it within 250 ms (${took})`)
        check(password.typed === "" && password.given === "", "and nothing of it is left")
        asleep()
      })
    })
  }

  // What Hyprland says of the lock, as it is asked for again.
  function held(answer, then) { sh.run(`printf '#!/bin/sh\\necho ${answer}\\n' >"$(command -v hyprctl)"`, then) }

  // The lid shut while the right password is being checked.
  function asleep() {
    rules("nova-lock-password", "auth optional pam_exec.so quiet /bin/sleep 0.2\n" + auth, () => locked(() => {
      const password = service.password
      held("true", () => {
        type("right")
        check(password.checking, "the check is under way")
        service.lockForSleep()
        check(!password.checking && password.typed === "" && password.given === "", "a sleep ends it, and nothing of the password is left")
        waiter.stays(() => service.locked && !service.leaving && password.failure === "", "it opens nothing, and nothing is said", () => {
          type("right")
          waiter.when(() => service.sessionOpen, "typed again it opens the lock", () => held("false", limited))
        })
      })
    }))
  }

  // pam_faillock says why it refuses, in lines of its own, before PAM asks.
  function limited() {
    const said = `auth optional pam_echo.so The account is locked due to 3 failed logins.\nauth optional pam_echo.so (9 minutes left to unlock)\n`
    rules("nova-lock-password", said + "auth optional pam_exec.so quiet expose_authtok /bin/false\nauth required pam_deny.so\n", () => locked(() => {
      type("right")
      waiter.when(() => service.password.failure !== "", "the check ends", () => {
        check(service.password.failure === "Too many tries. Try again in 9 minutes.", "the system's limit is said, with its minutes: " + service.password.failure)
        code()
      })
    }))
  }

  // A second question of PAM's, a one-time code's, which no module here asks.
  QtObject {
    id: asking
    property string config: ""
    property string message: "Password:"
    property bool responseRequired: true
    property var answers: []
    function start() { return true }
    function abort() {}
    function respond(text) { answers = answers.concat([text]) }
  }
  function code() {
    const pam = service.passwordPam
    service.passwordPam = asking
    type("right")
    service.password.heard()
    asking.message = "Verification code: "
    service.password.heard()
    check(!service.password.checking && service.password.prompt === "Verification code:", "a second question of PAM's is put to the person")
    type("123456")
    check(asking.answers.join() === "right,123456" && service.password.checking, "and answered with what they type next")
    service.password.clear()
    service.passwordPam = pam
    silent()
  }

  // A module that never answers.
  function silent() {
    rules("nova-lock-password", "auth required pam_exec.so quiet expose_authtok /bin/sleep 60\n", () => {
      service.patience.interval = 300
      type("right")
      waiter.when(() => service.password.failure !== "", "a check that never ends is given up", () => {
        check(service.password.failure === "Could not check the password. Try again." && !service.password.checking && service.locked,
          "that is said, and the field is free again")
        slow()
      })
    })
  }

  // Slow, but it says something now and then.
  function slow() {
    const step = "auth optional pam_exec.so quiet /bin/sleep 0.5\nauth optional pam_echo.so Wait\n"
    rules("nova-lock-password", step.repeat(4) + auth, () => {
      service.patience.interval = 1500
      type("right")
      waiter.when(() => service.sessionOpen, "a check that goes on is not given up", () => locked(gone))
    })
  }

  // Without Nova's own file the system's rules open the lock.
  function gone() {
    rules("system-auth", auth, () => sh.run("rm \"$HOME/pam/nova-lock-password\"", () => {
      service.patience.interval = 45000
      type("right")
      waiter.when(() => service.sessionOpen, "without Nova's rules the system's open it", none)
    }))
  }

  // pam_unix lets an account without a password in and asks nothing.
  function none() {
    rules("nova-lock-password", auth, () => locked(() => {
      service.passwordPam.config = "nova-lock-password"
      const password = service.password
      let asked = false
      service.passwordPam.activeChanged.connect(() => asked = true)
      keys.keyClick(Qt.Key_Return)
      check(asked && !password.checking, "Return with nothing typed asks PAM, and says nothing of it")
      waiter.when(() => !password.blank, "PAM wants a password", () => {
        check(service.locked && password.failure === "" && password.prompt === "", "an account with one is not let in, nor told off")
        keys.keyClick(Qt.Key_Return)
        type("right")
        waiter.when(() => service.sessionOpen, "a password typed meanwhile opens the lock", () => {
          rules("nova-lock-password", "auth sufficient pam_permit.so\n", () => locked(() => {
            keys.keyClick(Qt.Key_Return)
            waiter.when(() => service.sessionOpen, "an account without a password is let in", finish)
          }))
        })
      })
    }))
  }
}
