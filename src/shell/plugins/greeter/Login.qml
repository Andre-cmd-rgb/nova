import QtQuick
import Quickshell.Services.Greetd

// A login through greetd, one at a time. enter() hands over an account and its
// password; greetd asks PAM, and either the login is refused, with why in
// <failure>, or welcome() says the person is in, and start() gives greetd the
// desktop, which runs once the login screen has gone.
QtObject {
  id: login

  // Quickshell's own, or a test's.
  property var greetd: Greetd
  property bool checking: false
  property string failure: ""

  signal welcome()
  signal started()

  // The password, until PAM asks for it, and whether it has; and what PAM has
  // said meanwhile.
  property string held: ""
  property bool given: false
  property string said: ""

  function enter(account, password) {
    if (checking || greetd.state !== GreetdState.Inactive) return
    held = password
    given = false
    said = ""
    failure = ""
    checking = true
    greetd.createSession(account)
  }

  function start(command, environment) {
    greetd.launch(command, environment, false)
  }

  function refuse(why) {
    held = ""
    failure = lockedFor(said) || said || why
    if (greetd.state !== GreetdState.Inactive) greetd.cancelSession()
    settled.restart()
  }

  // greetd answers a login called off too, and Quickshell would take that answer
  // for the next one's, were it asked at once.
  property Timer settled: Timer {
    interval: 200
    onTriggered: login.checking = false
  }

  // faillock's two lines, "The account is locked due to 3 failed logins." and
  // "(10 minutes left to unlock)", in the lock screen's words.
  function lockedFor(text) {
    const minutes = text.match(/\((\d+)[^()]*\)\s*$/)
    return minutes ? "Too many tries. Try again in " + minutes[1] + (minutes[1] === "1" ? " minute." : " minutes.") : ""
  }

  property Connections answers: Connections {
    target: login.greetd

    function onAuthMessage(message, error, responseRequired, echoResponse) {
      if (!responseRequired) {
        login.said = (login.said + " " + message).trim()
      } else if (login.given) {
        // A second question, a one-time code's say, is for a text login to ask.
        login.said = ""
        login.refuse("Press Ctrl+Alt+F2, and log in there.")
      } else {
        login.given = true
        login.greetd.respond(login.held)
        login.held = ""
      }
    }

    function onAuthFailure(message) {
      // The right password, and greetd cannot ask for the new one.
      const expired = message.includes("NEW_AUTHTOK_REQD")
      if (expired) login.said = ""
      login.refuse(expired ? "Your password has expired. Press Ctrl+Alt+F2, and log in there to change it." : "Wrong password")
    }
    // After a refusal it is only that greetd cannot call off what has failed.
    function onError(error) { if (login.failure === "") login.refuse("Could not log in. Try again.") }

    function onReadyToLaunch() {
      login.held = ""
      login.welcome()
    }

    function onLaunched() { login.started() }
  }
}
