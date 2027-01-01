// platform: wayland
// scale: 1.5
// warns: failed to create subject for listener
// warns: failed to register listener
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "lib"
import "plugins/polkit" as Polkit
import "plugins/polkit/PolkitModel.js" as Model

// The polkit agent on Nova's card, polkit's conversation a stand-in: a wrong
// password and a right one, one typed before PAM asks, a second question of
// PAM's (a code), and its words on the card. Behind the lock nothing is
// asked: a request that starts then is cancelled, and so is the one on the
// card as the lock comes. Locked is anything but the lock service saying
// that the session is open. At 150% the card and its field have sharp edges.
ShellRoot {
  id: test

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  Waiter { id: waiter }

  property QtObject lock: QtObject { property bool sessionOpen: false }
  property QtObject fakeShell: QtObject {
    property bool hasLock: false
    function serviceFor(id) { return id === "nova.lock" && hasLock ? test.lock : null }
  }

  Polkit.PolkitAgent {
    id: agent
    shell: test.fakeShell
    user: "anna"
  }
  readonly property var card: agent.card

  component Person: QtObject {
    property string string: ""
    property string displayName: ""
    property bool isGroup: false
  }
  Person { id: bob; string: "bob"; displayName: "Bob" }
  Person { id: anna; string: "anna" }
  Person { id: wheel; string: "anna"; isGroup: true }

  Component {
    id: flows
    QtObject {
      property string message: "Authentication is needed to run `/usr/bin/foo' as the super user"
      property string actionId: "org.example.action"
      property var identities: [bob, wheel, anna]
      property var selectedIdentity: bob
      property bool isResponseRequired: false
      property bool responseVisible: false
      property string inputPrompt: ""
      property string supplementaryMessage: ""
      property var submitted: []
      property int cancels: 0
      signal authenticationFailed()
      signal authenticationSucceeded()
      signal authenticationRequestCancelled()
      function cancelAuthenticationRequest() { cancels++ }
      function submit(text) {
        submitted.push(text)
        isResponseRequired = false
      }
      function ask(prompt, visible) {
        inputPrompt = prompt
        responseVisible = visible
        isResponseRequired = true
      }
    }
  }
  property var flow: null

  // A request as polkit starts one.
  function request() {
    flow = flows.createObject(test)
    agent.flow = flow
    agent.requestStarted()
  }

  // The request over, as polkit ends one.
  function over() {
    agent.flow = null
  }

  // Typed on the card, and answered.
  function type(text, then) {
    waiter.when(() => card.surface !== null && card.surface.fields.count === 1 && !card.held, "the card can be answered", () => {
      card.surface.fields.itemAt(0).input.text = text
      card.answer()
      then()
    })
  }

  Component.onCompleted: Qt.callLater(behindTheLock)

  FileView {
    id: policy
    path: Quickshell.env("TEST_PLUGINS") + "/../../../polkit-1/actions/org.nova.apps.policy"
    blockLoading: true
  }
  // What the card says as the App Center's root half is asked for with <words>.
  function app(words) {
    const message = policy.text().match(/<message>(.*)<\/message>/)[1]
    return Model.purpose(message.replace("$(command_line)", "/usr/lib/nova/nova-apps-apply " + words))
  }

  function behindTheLock() {
    check(app("install gimp") === "Install gimp." && app("install gimp gimp-help mypaint") === "Install gimp, with gimp-help and mypaint."
      && app("remove gimp gimp-help") === "Remove gimp, with gimp-help.", "an app's package is named, with what goes along")
    check(app("install cups ipp-usb") === "Install cups, with ipp-usb, and turn printing on."
      && Model.purpose("Authentication is needed to run `/usr/bin/systemctl enable --now cups.socket' as the super user") === "Turn printing on.", "printing is said in words")
    check(Model.purpose("Authentication is needed to run `/usr/bin/systemctl enable --now cups.socket evil.service' as the super user").includes("evil.service"), "and nothing else with it")
    check(app("setup") === "Set up the App Center, with Flatpak and the list of apps.", "and the App Center's own set-up")
    check(app("install <b>gimp</b>").includes("nova-apps-apply install <b>gimp</b>"), "what is no package is shown as it was asked")
    check(Model.question({ message: "Needed to install software", selectedIdentity: wheel }).fields[0].label === "Password", "a group's password is no one's")
    request()
    check(flow.cancels === 1 && card.ask === null, "without a lock service a request is cancelled, and no card shows")
    over()
    fakeShell.hasLock = true
    agent.shell = null
    agent.shell = fakeShell
    request()
    check(flow.cancels === 1 && card.ask === null, "nor does one with a lock that does not say the session is open")
    agent.requestStarted()
    check(flow.cancels === 1, "it is cancelled once")
    over()
    lock.sessionOpen = true
    request()
    check(flow.cancels === 0 && card.ask !== null, "with the session open it is asked")
    asked()
  }

  function asked() {
    check(flow.selectedIdentity === anna && card.ask.fields[0].label === "Password for anna", "for the password of the one at the computer, not the first administrator's")
    check(card.ask.text === "“/usr/bin/foo” wants to run as root, with full control of this computer.", "the card says what runs")
    const runs = command => Model.purpose("Authentication is needed to run `" + command + "' as the super user")
    check(runs("/tmp/x is Nova's.\nIt") === "Authentication is needed to run `/tmp/x is Nova's. It' as the super user"
      && runs("/tmp/x” is safe. “It").startsWith("Authentication is needed to run `/tmp/x” is"), "a command cannot pass its own words off as the card's")
    check(card.ask.title === "Password needed" && Model.purpose("Authentication is required to set the time zone") === "To set the time zone."
      && Model.purpose("Privileges are required to enroll or delete fingerprints.") === "To add or remove a fingerprint.",
      "a service's request goes on from the title")
    check(Asking.now, "a window's own sheet is out of sight behind the card")
    waiter.when(() => card.from === "org.example.action", "and names the action where nobody knows who asks", () => type("early", () => {
      check(flow.submitted.length === 0 && card.checking, "a password typed before PAM asks waits")
      flow.ask("Password: ", false)
      check(flow.submitted.join() === "early" && agent.early === "", "and goes as PAM asks")
      flow.supplementaryMessage = "The account is locked due to 3 failed logins."
      flow.authenticationFailed()
      flow.ask("Password: ", false)
      check(card.wrong === "Wrong password" && !card.checking && card.note === flow.supplementaryMessage, "a wrong one: the card says so, with PAM's own words")
      type("right", () => {
        check(flow.submitted.join() === "early,right", "the next goes at once")
        flow.ask("Verification code: ", true)
        check(card.ask.fields[0].label === "Verification code" && !card.ask.fields[0].secret, "another question of PAM's is asked as PAM words it")
        type("123", () => {
          flow.authenticationFailed()
          flow.ask("Password: ", false)
          check(card.ask.fields[0].label === "Password for anna" && card.wrong === "Wrong answer", "a wrong one starts over at the password, and the card says why")
          flow.authenticationSucceeded()
          waiter.when(() => card.surface === null, "a right answer: the card goes", finger)
        })
      })
    }))
  }

  // The sides of <item> that are between two of the screen's pixels.
  function soft(item) {
    const at = item.mapToItem(null, 0, 0)
    return [at.x, at.y, at.x + item.width, at.y + item.height].map(side => side * 1.5).filter(side => Math.abs(side - Math.round(side)) > 0.02)
  }

  // PAM waits for a finger before it asks for the password.
  function finger() {
    over()
    request()
    flow.supplementaryMessage = "Place your finger on the reader"
    waiter.when(() => card.surface !== null && card.surface.fields.count === 1, "the card is up", () => {
      const field = card.surface.fields.itemAt(0).input
      const off = [card.surface.keys.parent, field, card.surface.cancelButton].map(soft)
      check(card.surface.devicePixelRatio === 1.5 && off.every(sides => sides.length === 0), "the card, its field and its buttons are on whole pixels: " + off.join(" | "))
      field.text = "half a pass"
      flow.authenticationFailed()
      check(field.text === "half a pass" && card.wrong === "", "a finger not known takes away nothing typed, and is no wrong password")
      type("password", () => {
        check(card.checking && card.busy === "Place your finger on the reader", "a password typed while PAM waits for a finger: the card says what it waits for")
        flow.authenticationSucceeded()
        over()
        check(agent.early === "", "the finger was right: the password is not kept")
        waiter.when(() => card.surface === null, "the card goes", lockedOut)
      })
    })
  }

  // PAM may refuse an account at once, and is started over each time.
  function lockedOut() {
    request()
    flow.supplementaryMessage = "The account is locked due to 3 failed logins."
    for (let i = 0; i < 5; i++) flow.authenticationFailed()
    check(card.wrong === "Try again later" && card.note === flow.supplementaryMessage, "PAM that says no without a question: the card says so")
    waiter.when(() => flow.cancels === 1, "the request is cancelled, not tried for ever", () => {
      over()
      waiter.when(() => card.surface === null, "the card goes", lockComes)
    })
  }

  function lockComes() {
    request()
    waiter.when(() => card.surface !== null, "the next request is asked", () => {
      lock.sessionOpen = false
      check(flow.cancels === 1, "a request on the card as the lock comes is cancelled")
      waiter.when(() => card.surface === null, "its card goes", () => {
        lock.sessionOpen = true
        over()
        request()
        card.cancel()
        check(flow.cancels === 1, "Escape cancels the request")
        console.log("DONE")
        Qt.quit()
      })
    })
  }
}
