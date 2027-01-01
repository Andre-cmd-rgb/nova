import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Polkit
import "../prompts" as Prompts
import "../prompts/PromptsModel.js" as PromptsModel
import "PolkitModel.js" as Model

// Nova's polkit agent: an app that needs root, or anything else polkit
// guards, asks on Nova's card (plugins/prompts/PromptCard.qml). The card
// says what polkit says the request is for, who asks (bin/asker) and whose
// password is meant, and passes on PAM's own words, such as an account
// locked for too many wrong passwords.
//
// Nothing is asked while the screen is locked: what is typed "to unlock"
// must not answer a program behind the lock. A request that starts then is
// cancelled, and so is the one on the card as the lock comes; the program
// can ask again. Locked is anything but the lock service saying that the
// session is open, so also a shell that does not know yet.
Item {
  id: agent

  // Injected by the shell.
  property var shell: null
  readonly property var lockService: shell ? shell.serviceFor("nova.lock") : null
  readonly property bool locked: !lockService || !lockService.sessionOpen

  property string user: Quickshell.env("USER") || ""

  // polkit's conversation for the request under way.
  property var flow: listener.item ? listener.item.flow : null
  property var refused: null
  // Answered before PAM asked: sent as it does.
  property string early: ""
  // How often PAM has said no since it last asked something.
  property int unasked: 0
  readonly property alias card: card
  readonly property string asks: decodeURIComponent(String(Qt.resolvedUrl("bin/asker")).replace(/^file:\/\//, ""))

  function question() {
    return PromptsModel.question(Model.question(flow))
  }

  function requestStarted() {
    if (!flow || locked) return refuse()
    early = ""
    // polkit lists the administrators in no useful order: the one at the
    // computer comes first.
    const me = Array.from(flow.identities || []).find(identity => !identity.isGroup && identity.string === user)
    if (me && flow.selectedIdentity !== me) flow.selectedIdentity = me
    card.show(question())
    // A line kept for it, so that the card does not grow.
    card.from = " "
    asker.action = String(flow.actionId || "")
    asker.exec([asks, asker.action])
  }

  function refuse() {
    if (!flow || flow === refused) return
    refused = flow
    console.info("nova polkit agent: a request was refused: the session is locked, or not known to be open yet")
    cancel()
  }

  // PAM has a question, the same one again after a wrong answer, or another
  // (a code after the password).
  function asked() {
    if (!flow || !flow.isResponseRequired || !card.ask) return
    unasked = 0
    const next = question()
    if (JSON.stringify(next.fields) !== JSON.stringify(card.ask.fields)) {
      early = ""
      const from = card.from, wrong = card.wrong
      card.show(next)
      card.from = from
      if (wrong !== "") card.refuse(wrong)
    } else if (early !== "") {
      flow.submit(early)
      early = ""
    } else {
      card.checking = false
    }
  }

  // PAM said no, and Quickshell starts it over. With nothing answered it was
  // a finger that was not known, and a password may be half typed. But where
  // PAM asks nothing at all, of an account locked out, it would go on for ever.
  function failed() {
    if (card.checking && early === "")
      return card.refuse(/^Password/.test(card.ask.fields[0].label) ? "Wrong password" : "Wrong answer")
    if (++unasked !== 5) return
    const its = flow
    card.refuse("Try again later")
    Qt.callLater(() => { if (flow === its) cancel() })
  }

  function answer(text) {
    if (flow && flow.isResponseRequired) flow.submit(text)
    else early = text
  }

  function cancel() {
    early = ""
    card.leave()
    if (flow) flow.cancelAuthenticationRequest()
  }

  onLockedChanged: if (locked) refuse()
  // Whichever polkit announces first, the request or its flow.
  onFlowChanged: {
    early = ""
    unasked = 0
    if (!flow) card.leave()
    else if (locked) refuse()
  }

  Connections {
    target: agent.flow
    function onIsResponseRequiredChanged() { agent.asked() }
    function onAuthenticationFailed() { agent.failed() }
    function onAuthenticationSucceeded() { card.leave() }
    function onAuthenticationRequestCancelled() { card.leave() }
  }

  Prompts.PromptCard {
    id: card
    windowName: "nova-polkit"
    note: agent.flow ? String(agent.flow.supplementaryMessage || "") : ""
    // PAM's turn, after a password typed before it asked: "Place your finger…"
    busy: agent.early !== "" && note !== "" ? note : "Checking…"
    onAnswered: texts => agent.answer(texts[0])
    onCancelled: agent.cancel()
  }

  Process {
    id: asker
    property string action: ""
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        const who = PromptsModel.oneLine(text, 300)
        card.from = who !== "" ? "Asked " + who : asker.action
      }
    }
  }

  // polkit takes one agent a session. A shell started again can come before
  // polkit has let go of the last one's, so a refusal is tried again, later
  // each time and not for ever: another agent may be there to stay.
  Loader {
    id: listener
    sourceComponent: PolkitAgent {
      path: "/org/nova/PolkitAgent"
      onAuthenticationRequestStarted: agent.requestStarted()
    }
  }

  Timer {
    property int tries: 0
    interval: 2000 * Math.pow(4, tries)
    repeat: true
    running: tries < 4 && !(listener.item && listener.item.isRegistered)
    onTriggered: {
      tries++
      console.info("nova polkit agent: polkit has not taken it; another agent may run in this session")
      listener.active = false
      listener.active = true
    }
  }
}
