import QtQuick
import Quickshell
import Quickshell.Services.Greetd
import "plugins/greeter"
import "lib"

// What a login on the login screen says when it is refused, and that no answer
// of greetd's leaves the field stuck: with a stand-in for greetd, whose PAM
// says what this test has it say.
ShellRoot {
  id: test

  QtObject {
    id: greetd
    property int state: GreetdState.Inactive
    property var told: []
    signal authMessage(string message, bool error, bool responseRequired, bool echoResponse)
    signal authFailure(string message)
    signal error(string error)
    signal readyToLaunch()
    signal launched()
    function createSession(user) {
      state = GreetdState.Authenticating
      told.push("create " + user)
    }
    function cancelSession() {
      state = GreetdState.Inactive
      told.push("cancel")
    }
    function respond(text) { told.push("answer " + text) }
    function launch(command, environment, quit) { told.push("launch " + command.join(" ")) }
  }

  property int welcomes: 0

  Login {
    id: login
    greetd: greetd
    onWelcome: test.welcomes++
  }

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function same(got, want, what) {
    check(got === want, what + (got === want ? "" : ": got '" + got + "', want '" + want + "'"))
  }

  // Ada types <password>, and PAM asks for it.
  function ask(password) {
    greetd.told = []
    login.enter("ada", password)
    greetd.authMessage("Password: ", false, true, false)
  }

  // Whether the field is free again; greetd has answered the cancelled login by
  // then, so that the next one is not taken for it.
  function open() {
    return !login.checking && greetd.state === GreetdState.Inactive && login.held === ""
  }

  readonly property var steps: [
    () => {
      ask("wrong")
      same(greetd.told.join(), "create ada,answer wrong", "the password is given when PAM asks")
      same(login.held, "", "and is kept no longer")
      check(login.checking, "a check is under way")
      login.enter("ada", "again")
      same(greetd.told.length, 2, "one login at a time")
      greetd.authFailure("pam_authenticate: AUTH_ERR")
      same(login.failure, "Wrong password", "a refusal is said in words")
      greetd.error("i/o error: Broken pipe (os error 32)")
      same(login.failure, "Wrong password", "and stands, as greetd cannot call off what has failed")
      check(login.checking, "the field waits for greetd to be done with it")
    },
    () => {
      login.enter("ada", "wrong")
      greetd.authMessage("The account is locked due to 3 failed logins.", false, false, false)
      greetd.authMessage("(10 minutes left to unlock)", false, false, false)
      greetd.authMessage("Password: ", false, true, false)
      greetd.authFailure("pam_authenticate: AUTH_ERR")
      same(login.failure, "Too many tries. Try again in 10 minutes.", "an account locked for a while says for how long")
    },
    () => {
      ask("right")
      greetd.authMessage("One-time code: ", false, true, true)
      same(login.failure, "Press Ctrl+Alt+F2, and log in there.", "a question the login screen cannot ask says where it can be answered")
    },
    () => {
      ask("old")
      greetd.authMessage("You are required to change your password immediately (password expired).", false, false, false)
      greetd.authFailure("pam_acct_mgmt: NEW_AUTHTOK_REQD")
      same(login.failure, "Your password has expired. Press Ctrl+Alt+F2, and log in there to change it.", "an expired password says where it can be changed")
    },
    () => {
      ask("")
      same(greetd.told.join(), "create ada,answer ", "an empty password is an answer like another")
      greetd.authFailure("pam_authenticate: AUTH_ERR")
      same(login.failure, "Wrong password", "where it is not the right one")
    },
    () => {
      ask("right")
      greetd.error("the session could not be made")
      same(login.failure, "Could not log in. Try again.", "trouble of greetd's own is said")
    },
    () => {
      ask("right")
      same(login.failure, "", "a new try starts without the last one's failure")
      greetd.state = GreetdState.ReadyToLaunch
      greetd.readyToLaunch()
      same(test.welcomes, 1, "the right password is in, once")
      login.start(["desktop"], [])
      same(greetd.told.join(), "create ada,answer right,launch desktop", "and the desktop starts")
      console.log("DONE")
      Qt.quit()
    }
  ]

  function go(at) {
    steps[at]()
    if (at + 1 < steps.length) waiter.when(open, "the field is free again after try " + (at + 1), () => go(at + 1))
  }

  Waiter { id: waiter }

  Component.onCompleted: go(0)
}
