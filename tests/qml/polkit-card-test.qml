// platform: wayland
// stub: bin/nova-hw-laptop-closed refusing
import QtQuick
import Quickshell
import Quickshell.Io

// The polkit agent's card, the real PolkitAgent.qml with a stand-in for the
// agent Quickshell registers on the system bus, which a test cannot reach: no
// card while nothing asks; a request makes it, with what it is for and the
// field; the password goes to PAM as typed and the field is emptied; a wrong
// one keeps the card; a right one, a moment later, takes it away; and the
// next request makes it again, its field empty. The lid check is a stub that
// says the lid is shut, so the card asks for the password, not the finger.
// Then the lid opens, with the reader in polkit's PAM file (a copy in the
// test's home): the card says to touch the sensor while PAM waits on the
// reader, shakes and says so for a finger that does not match, and shows
// the field once PAM asks for the password; fprintd's own request to add a
// finger opens on the field, and a Return before PAM asks sends the
// password as it does. Each step waits for the card shown and the lid read;
// "a moment" is the card's own 300 ms as it goes, measured: there as the
// answer comes, gone no sooner than 300 ms after (less Qt's 5% for a coarse
// timer); how much later is not asked, a loaded machine being late by any
// amount, and the wait fails it if it never goes.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  property Item stage: Item {}
  property var agent: null
  property var polkit: null
  // The lock service, saying the session is open: the agent asks nothing
  // otherwise (polkit-lock-test).
  property QtObject fakeShell: QtObject {
    property QtObject lock: QtObject { property bool sessionOpen: true }
    function serviceFor(id) { return id === "nova.lock" ? lock : null }
  }

  function check(name, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  // What PAM's conversation is, as the agent reads it.
  property QtObject flow: QtObject {
    property string message: "Authentication is needed to run `/usr/bin/foo' as the super user"
    property string actionId: "org.freedesktop.policykit.exec"
    property bool isResponseRequired: true
    property bool responseVisible: false
    property string inputPrompt: "Password: "
    property string supplementaryMessage: ""
    property bool supplementaryIsError: false
    property bool failed: false
    // The account polkit chose, as Quickshell's Identity has it.
    property QtObject selectedIdentity: QtObject {
      property string displayName: "andres"
      property string string: "unix-user:andres"
      property bool isGroup: false
    }
    property var submitted: []
    signal authenticationFailed()
    signal authenticationSucceeded()
    signal authenticationRequestCancelled()
    function submit(text) { submitted = submitted.concat([text]) }
    function cancelAuthenticationRequest() { authenticationRequestCancelled() }
  }

  FileView {
    id: installed
    path: Quickshell.env("TEST_PLUGINS") + "/polkit/PolkitAgent.qml"
    blockLoading: true
  }

  FileView {
    id: model
    path: Quickshell.env("TEST_PLUGINS") + "/polkit/PolkitModel.js"
    blockLoading: true
  }

  // polkit's PAM file, with the reader in it, as Nova's has.
  FileView {
    id: pamCopy
    path: test.home + "/polkit-1"
    printErrors: false
    onSaved: modelCopy.setText(model.text())
  }

  // The lid stub's answer: open for as many asks as this says.
  FileView {
    id: lidOpen
    path: test.home + "/refusals"
    printErrors: false
    onSaved: test.finger()
  }

  FileView {
    id: modelCopy
    path: test.home + "/polkit/PolkitModel.js"
    printErrors: false
    onSaved: agentCopy.setText(test.standIn(installed.text()))
  }

  FileView {
    id: agentCopy
    path: test.home + "/polkit/PolkitAgent.qml"
    printErrors: false
    onSaved: test.begin()
  }

  // The agent's file with its PolkitAgent, which registers on the system
  // bus, taken out for an object of the same id that the test drives, and
  // polkit's PAM file read from the test's home.
  function standIn(text) {
    text = text.replace('path: "/etc/pam.d/polkit-1"', 'path: "' + test.home + '/polkit-1"')
    const at = text.indexOf("\n  PolkitAgent {")
    let depth = 0, end = text.indexOf("{", at)
    for (; end < text.length; end++) {
      if (text[end] === "{") depth++
      else if (text[end] === "}" && --depth === 0) break
    }
    return text.slice(0, at) + "\n  QtObject { id: polkit; objectName: \"polkit\"; property bool isActive: false; property var flow: null }"
      + text.slice(end + 1)
  }

  // The first item under <item> whose text is <text>.
  function shows(item, text) {
    if (!item) return false
    if (item.visible === false) return false
    if (item.text === text) return true
    const below = item.contentItem ? [item.contentItem] : item.children
    for (const child of below) if (shows(child, text)) return true
    return false
  }

  Component.onCompleted: pamCopy.setText("auth [success=ignore default=1] pam_exec.so quiet seteuid /usr/lib/nova/bin/nova-fingerprint-allowed\n"
    + "-auth sufficient pam_fprintd.so timeout=15\nauth include system-auth\n")

  function begin() {
    const made = Qt.createComponent("file://" + home + "/polkit/PolkitAgent.qml")
    if (made.status !== Component.Ready) {
      check("the agent loads", made.errorString(), "")
      return finish()
    }
    agent = made.createObject(stage, { shell: test.fakeShell })
    polkit = Array.from(agent.data).find(item => item.objectName === "polkit")
    check("nothing asks: no card", agent.surface, null)
    ask()
    when(cardUp, "a request: the card is made, and shown", asked)
  }

  // The card made, shown, and the lid read.
  function cardUp() {
    return agent.surface !== null && agent.surface.visible && !agent.lidCheck.running
  }

  // When the card last went.
  property double goneAt: 0
  Connections {
    target: test.agent
    function onSurfaceChanged() { if (test.agent.surface === null) test.goneAt = Date.now() }
  }

  // A request, as the agent hears one.
  function ask() {
    polkit.flow = flow
    polkit.isActive = true
    agent.start()
  }

  function asked() {
    check("a request: the card is made, and shown", [agent.surface !== null, agent.surface?.visible], [true, true])
    check("saying what the request is for, and whose password it asks for",
      [shows(agent.surface, "Authorize running '/usr/bin/foo'"), shows(agent.surface, "Password for andres")], [true, true])
    agent.surface.field.text = "one two"
    agent.answer()
    check("the password goes to PAM as typed, and the field is emptied", [flow.submitted, agent.surface.field.text, agent.checking],
      [["one two"], "", true])
    flow.authenticationFailed()
    check("a wrong one: the card stays, and says so", [agent.surface !== null, agent.wrong, shows(agent.surface, "Wrong")], [true, true, true])
    const rightAt = Date.now()
    flow.authenticationSucceeded()
    polkit.isActive = false
    check("a right one: the card stays a moment", [agent.surface !== null, agent.lingering.running], [true, true])
    when(() => agent.surface === null, "and then goes", () => {
      const after = goneAt - rightAt
      check("a moment: gone 300 ms after (" + after + " ms)", after >= 285, true)
      gone()
    })
  }

  function gone() {
    ask()
    when(cardUp, "the next request makes it again", () => {
      check("the next request makes it again, its field empty", [agent.surface !== null, agent.surface?.field.text], [true, ""])
      wrongThenCancel()
    })
  }

  // A wrong password, then half another and Escape (cancel(), which the
  // field's Escape calls), then a new request while the card fades.
  function wrongThenCancel() {
    agent.surface.field.text = "bad"
    agent.answer()
    flow.authenticationFailed()
    agent.surface.field.text = "half"
    let cancelled = false
    flow.authenticationRequestCancelled.connect(() => { cancelled = true })
    agent.cancel()
    check("Escape cancels the request, and empties the field at once", [cancelled, agent.surface?.field.text], [true, ""])
    polkit.isActive = false
    check("the card fades", agent.lingering.running, true)
    // One with no account chosen, as polkit may ask.
    flow.selectedIdentity = null
    ask()
    when(cardUp, "a request while the last card fades: a card", () => {
      check("a request while the last card fades: a card, its field empty, and not on the last one's wrong password",
        [agent.surface !== null, agent.surface?.field.text, agent.wrong, agent.lingering.running], [true, "", false, false])
      check("with no account chosen, the field asks for a password", shows(agent.surface, "Enter password"), true)
      check("with the lid shut, the reader in PAM's file changes nothing", [agent.readerInPam, agent.byFinger], [true, false])
      flow.authenticationSucceeded()
      polkit.isActive = false
      when(() => agent.surface === null, "the card goes", () => lidOpen.setText("99\n"))
    })
  }

  // The lid open: PAM waits on the reader before it asks anything, and
  // says what pam_fprintd says (its info, or an error for a miss).
  function finger() {
    flow.isResponseRequired = false
    ask()
    when(() => cardUp() && !agent.lidShut, "with the lid open, a card", () => {
      check("PAM waits on the reader: the sensor's glyph, what to do, and no field",
        [agent.byFinger, shows(agent.surface, "\u{F0237}"), shows(agent.surface, "Touch the sensor"), agent.surface.field.visible],
        [true, true, true, false])
      flow.supplementaryIsError = false
      flow.supplementaryMessage = "Place your right index finger on the fingerprint reader"
      check("pam_fprintd's own words for it are not shown", [shows(agent.surface, "Touch the sensor"), agent.missed], [true, false])
      flow.supplementaryIsError = true
      flow.supplementaryMessage = "Failed to match fingerprint"
      check("a finger that does not match: the card shakes, in the error colours, and says so",
        [agent.missed, agent.failing, shows(agent.surface, "Not recognised"), agent.byFinger], [true, true, true, true])
      flow.supplementaryIsError = false
      flow.supplementaryMessage = "Place your right index finger on the fingerprint reader"
      when(() => !agent.missed, "and then waits on the reader again", () => {
        check("and then waits on the reader again", [shows(agent.surface, "Touch the sensor"), agent.failing], [true, false])
        // Three misses, or the reader's timeout: PAM asks for the password.
        flow.supplementaryMessage = "Verification timed out"
        flow.isResponseRequired = true
        check("PAM gives up on the reader: the password field",
          [agent.byFinger, agent.surface.field.visible, shows(agent.surface, "Enter password"), shows(agent.surface, "Touch the sensor")],
          [false, true, true, false])
        flow.authenticationSucceeded()
        polkit.isActive = false
        when(() => agent.surface === null, "the card goes", enrol)
      })
    })
  }

  // fprintd's own request, to add a finger: the program asking holds the
  // reader, so the card opens on the field though the lid is open; PAM
  // asks only once it has found the reader taken, and a Return before
  // that sends the password when it does.
  function enrol() {
    flow.actionId = "net.reactivated.fprint.device.enroll"
    flow.isResponseRequired = false
    flow.submitted = []
    ask()
    when(() => cardUp() && !agent.lidShut, "adding a finger: a card", () => {
      check("adding a finger: the field from the start", [agent.byFinger, agent.surface.field.visible], [false, true])
      agent.answer()
      check("Return on an empty field before PAM asks does nothing", [flow.submitted, agent.checking], [[], false])
      agent.surface.field.text = "early"
      agent.answer()
      check("Return before PAM asks: nothing goes yet, and the field keeps it",
        [flow.submitted, agent.surface.field.text, agent.checking], [[], "early", true])
      flow.isResponseRequired = true
      check("PAM asks: it goes then, and the field is emptied",
        [flow.submitted, agent.surface.field.text, agent.checking, agent.answerWhenAsked], [["early"], "", true, false])
      finish()
    })
  }

  // <then> once <ready> holds, looked at every 50 ms; <what> fails after 5 s.
  function when(ready, what, then) {
    waiter.ready = ready
    waiter.what = what
    waiter.then = then
    waiter.left = 100
    waiter.restart()
  }
  Timer {
    id: waiter
    property var ready: null
    property var then: null
    property string what: ""
    property int left: 0
    interval: 50
    repeat: true
    onTriggered: {
      if (ready()) {
        stop()
        then()
      } else if (--left <= 0) {
        stop()
        test.check(what, false, true)
        test.finish()
      }
    }
  }
}
