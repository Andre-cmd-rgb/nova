import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Polkit
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "PolkitModel.js" as PolkitModel

// Nova's polkit agent: when an app needs root, a card over the dimmed
// screen asks for the password, or the finger. One at a time, as PAM asks:
// "Touch the sensor" while PAM waits on the reader, which it does when
// /etc/pam.d/polkit-1 has it and the lid is open, with a shake and "Not
// recognised" for a finger that does not match; the password field as soon
// as PAM asks for a password, after three misses or the reader's timeout,
// and at once when the lid is shut and Nova's lid check skips the reader. A
// request of fprintd's own (adding or removing a finger) comes from the
// program that holds the reader, so it opens on the password too.
//
// The password is only ever the field's text. It goes to PAM on Return, or
// as soon as PAM asks when Return comes first, and is cleared then, and on
// Escape, on a wrong answer, when a request starts and when one ends.
//
// Nothing is asked while the screen is locked: a program of the user's could
// start pkexec behind the lock and take the fingerprint reader, and the next
// touch "to unlock" would authorise it. A request that starts then is
// cancelled at once, and the one on screen when the lock comes up too; the
// program asks again after the unlock. Locked is anything but the lock
// service saying the session is open (its sessionOpen): before it has loaded,
// and after a shell restart until it knows that no lock was left behind.
Item {
  id: agent

  // Injected by the shell.
  property var shell: null
  readonly property var lockService: shell ? shell.serviceFor("nova.lock") : null
  readonly property bool locked: !lockService || !lockService.sessionOpen

  // The request under way, and whether one is, polkit's.
  property var flow: polkit.flow
  property bool asking: polkit.isActive
  // The request refused last, so that it is cancelled once.
  property var refusedFlow: null

  // The [polkit] section of the theme's shell.toml.
  readonly property QtObject colors: Commons.Color.polkit
  readonly property string family: Style.font.menuFamily
  readonly property int lineHeight: Math.max(Style.space(42), Style.spacing.controlHeight)
  readonly property int padding: Style.spacing.panelPadding

  // ---------------------------------------------------------------- state

  // The request, copied from the flow, so that the card still reads the
  // same while it lingers after the flow is gone.
  property string requestMessage: ""
  property string action: ""
  // Whose password it asks for: the account polkit chose, "" for none.
  property string account: ""
  property bool awaitingAnswer: false
  property bool echo: false
  // A password went to PAM, and PAM has not answered yet; or Return came
  // before PAM asked, and the field's text goes when it does.
  property bool checking: false
  property bool answerWhenAsked: false
  // PAM said no: the card shows it in the error colours for a moment.
  property bool wrong: false
  // A finger that did not match, as pam_fprintd says while it waits on the
  // reader: shown the same way, and the reader waits again.
  property bool missed: false
  // Answered or cancelled: the card stays up a moment longer.
  property bool leaving: false
  property bool readerInPam: false
  // Asked again at each request: with the lid shut, the reader is out of
  // reach.
  property bool lidShut: false
  property int shake: 0

  readonly property bool shown: (asking || leaving) && !locked
  readonly property bool byFinger: readerInPam && !lidShut && !PolkitModel.readerHeldBy(action) && shown
    && !awaitingAnswer && !checking && !wrong
  readonly property bool failing: wrong || (byFinger && missed)
  readonly property color tint: failing ? colors.textError : colors.accent
  readonly property color ink: failing ? colors.textError : colors.text

  // The card's window, made while it is shown and gone after (null then):
  // it is up the moment a request starts, and holds nothing in between.
  readonly property var surface: cardLoader.item

  // One card for the finger and the password: a line, wide enough for a
  // field, and for what to do while PAM waits on the reader.
  readonly property int cardHeight: surface && surface.height > 0
    ? Math.min(lineHeight + padding * 2, surface.height - Style.gapsOut * 2)
    : lineHeight + padding * 2
  readonly property int cardWidth: Math.min(Style.space(312), Math.max(Style.space(260), (surface ? surface.width : 0) - Style.gapsOut * 2))

  // ---------------------------------------------------------------- the request

  // What the flow says now. A new question from PAM ends "Checking...".
  function follow() {
    if (!flow) return
    requestMessage = String(flow.message || "Authentication is needed...")
    action = String(flow.actionId || "")
    account = PolkitModel.accountName(flow.selectedIdentity)
    awaitingAnswer = !!flow.isResponseRequired
    echo = !!flow.responseVisible
    if (awaitingAnswer) checking = false
  }

  // The field emptied, while there is a card.
  function clearField() {
    if (surface) surface.field.text = ""
  }

  function start() {
    lingering.stop()
    leaving = false
    checking = false
    answerWhenAsked = false
    // A new request does not open on the last one's wrong password, or
    // missed finger.
    wrong = false
    wrongFor.stop()
    missed = false
    missedFor.stop()
    clearField()
    if (!lidCheck.running) lidCheck.running = true
    follow()
    Qt.callLater(takeKeys)
  }

  function forget() {
    requestMessage = ""
    action = ""
    account = ""
    awaitingAnswer = false
    echo = false
    checking = false
    answerWhenAsked = false
    wrong = false
    missed = false
    clearField()
  }

  // The keys go to the field; with none, to the card, for Escape.
  function takeKeys() {
    if (!shown || !surface) return
    if (byFinger) surface.keyCatcher.forceActiveFocus()
    else surface.field.forceActiveFocus()
  }

  // ---------------------------------------------------------------- the answer

  function answer() {
    if (!flow || !surface) return
    // Return before PAM asks (it is still on the reader, or waiting for it
    // to be free): the field keeps the text, and it goes when PAM asks.
    if (!flow.isResponseRequired) {
      if (surface.field.text === "") return
      answerWhenAsked = true
      checking = true
      return
    }
    answerWhenAsked = false
    checking = true
    wrong = false
    flow.submit(surface.field.text)
    clearField()
    surface.keyCatcher.forceActiveFocus()
  }

  function cancel() {
    clearField()
    checking = false
    answerWhenAsked = false
    leave()
    flow?.cancelAuthenticationRequest()
  }

  // A request that starts is asked, or refused behind the lock.
  function requestStarted() {
    if (locked) refuse()
    else start()
  }

  // The request cancelled, with nothing shown: the screen is locked.
  function refuse() {
    if (!flow || flow === refusedFlow) return
    refusedFlow = flow
    console.info("nova polkit agent: a request was refused: " + (!lockService || lockService.locked
      ? "the screen is locked"
      : "the session is not open yet (nova shell lock status: open, unlockedOnce, passwordPam)"))
    clearField()
    checking = false
    answerWhenAsked = false
    flow.cancelAuthenticationRequest()
  }

  onLockedChanged: if (locked) refuse()
  // Whichever polkit announces first, the request or its flow.
  onFlowChanged: if (locked && flow) refuse()

  function leave() {
    leaving = true
    lingering.restart()
  }

  function refused() {
    checking = false
    answerWhenAsked = false
    wrong = true
    clearField()
    wrongFor.restart()
    shaking.restart()
    Qt.callLater(takeKeys)
  }

  // Kept as properties, this and the lid check: tests/qml/polkit-card-test.qml
  // sees the card linger and the lid read.
  property Timer lingering: Timer {
    interval: 300
    onTriggered: {
      agent.leaving = false
      agent.forget()
    }
  }

  Timer {
    id: wrongFor
    interval: 1200
    onTriggered: agent.wrong = false
  }

  // What PAM said besides its questions. An error while it waits on the
  // reader is pam_fprintd's: the finger did not match, or the touch was not
  // read ("Failed to match fingerprint", "Place your finger on the reader
  // again"). Its other words, and anything said while the password is
  // asked, the card does not show.
  function heard() {
    if (!flow || !flow.supplementaryIsError || !flow.supplementaryMessage || !byFinger) return
    missed = true
    missedFor.restart()
    shaking.restart()
  }

  Timer {
    id: missedFor
    interval: 1200
    onTriggered: agent.missed = false
  }

  // A shake of the head: left, right, and back.
  Shake {
    id: shaking
    target: agent
  }

  // ---------------------------------------------------------------- the reader

  WatchedFile {
    path: "/etc/pam.d/polkit-1"
    onLoaded: agent.readerInPam = PolkitModel.fingerprintInPam(text())
    onLoadFailed: agent.readerInPam = false
  }

  // nova-hw-laptop-closed succeeds for a shut lid.
  property Process lidCheck: Process {
    command: ["nova-hw-laptop-closed"]
    onExited: code => agent.lidShut = code === 0
  }

  // ---------------------------------------------------------------- polkit

  PolkitAgent {
    id: polkit
    path: "/org/nova/PolkitAgent"

    onAuthenticationRequestStarted: agent.requestStarted()
    onIsActiveChanged: {
      if (isActive) agent.follow()
      else if (!agent.leaving) agent.forget()
    }
    onIsRegisteredChanged: {
      if (isRegistered) console.info("nova polkit agent registered")
      else console.warn("nova polkit agent is not registered; another agent may be running")
    }
  }

  Connections {
    target: agent.flow

    function onIsResponseRequiredChanged() {
      agent.follow()
      if (!agent.flow || !agent.flow.isResponseRequired) agent.clearField()
      else if (agent.answerWhenAsked) agent.answer()
      Qt.callLater(agent.takeKeys)
    }
    function onInputPromptChanged() { agent.follow() }
    function onSelectedIdentityChanged() { agent.follow() }
    function onResponseVisibleChanged() { agent.follow() }
    function onSupplementaryMessageChanged() {
      agent.follow()
      agent.heard()
    }
    function onFailedChanged() { agent.follow() }
    function onAuthenticationFailed() {
      agent.follow()
      agent.refused()
    }
    function onAuthenticationSucceeded() { agent.leave() }
    function onAuthenticationRequestCancelled() { agent.leave() }
  }

  // ---------------------------------------------------------------- the card

  LazyLoader {
    id: cardLoader
    active: agent.shown

    PanelWindow {
      id: cardWindow
      visible: true
      anchors { top: true; bottom: true; left: true; right: true }
      color: "transparent"
      WlrLayershell.namespace: "nova-polkit"
      WlrLayershell.layer: WlrLayer.Overlay
      WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
      exclusionMode: ExclusionMode.Ignore

      // What the agent reaches of the card.
      property alias field: field
      property alias keyCatcher: keyCatcher

      // Made as a request starts: the keys go to it then.
      Component.onCompleted: Qt.callLater(agent.takeKeys)

      Rectangle {
        anchors.fill: parent
        color: agent.colors.scrim
      }

      // A click anywhere gives the keys back to the card; it cancels nothing.
      MouseArea {
        anchors.fill: parent
        onClicked: agent.takeKeys()
      }

      BorderSurface {
        id: card
        anchors.centerIn: parent
        anchors.horizontalCenterOffset: agent.shake
        width: agent.cardWidth
        height: agent.cardHeight
        radius: Style.cornerRadius
        color: agent.colors.background
        frame: agent.failing
          ? Border.surfaceSpec("polkit", "border-error", agent.colors.borderError, Style.surfaceBorderWidth, "border-alpha")
          : Border.surfaceSpec("polkit", "border", agent.colors.border, Style.surfaceBorderWidth, "border-alpha")
        padding: agent.padding

        MouseArea {
          anchors.fill: parent
          onClicked: agent.takeKeys()
        }

        // The card's own keys, when the field does not have them: Escape
        // cancels, Return answers if PAM is asking.
        Item {
          id: keyCatcher
          anchors.fill: parent
          focus: true
          Keys.priority: Keys.BeforeItem
          Keys.onPressed: function (event) {
            if (event.key === Qt.Key_Escape) {
              agent.cancel()
            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
              if (agent.awaitingAnswer) agent.answer()
            } else {
              return
            }
            event.accepted = true
          }
        }

        // The sensor's glyph and what to do, while PAM waits on the reader;
        // a padlock and the password field when it asks for a password.
        Row {
          anchors.fill: parent
          anchors.leftMargin: card.inset.left
          anchors.topMargin: card.inset.top
          anchors.rightMargin: card.inset.right
          anchors.bottomMargin: card.inset.bottom
          spacing: Style.space(14)

          Text {
            id: padlock
            width: Style.space(26)
            height: agent.lineHeight
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            textFormat: Text.PlainText
            text: agent.byFinger ? "\u{F0237}" : "\u{F023}"
            color: agent.tint
            font.family: agent.family
            font.pixelSize: Style.font.iconLarge
          }

          Item {
            width: parent.width - padlock.width - parent.spacing
            height: agent.lineHeight

            // Dots, unless PAM asks for what is typed to show. Nothing can be
            // typed while PAM checks, or while the card says it was wrong.
            TextInput {
              id: field
              anchors.fill: parent
              verticalAlignment: TextInput.AlignVCenter
              clip: true
              visible: !agent.byFinger
              enabled: agent.shown
              readOnly: agent.checking || agent.wrong
              echoMode: agent.echo ? TextInput.Normal : TextInput.Password
              passwordCharacter: "•"
              cursorVisible: activeFocus && !agent.checking && !agent.wrong
              color: agent.ink
              selectionColor: Util.alpha(agent.colors.accent, 0.45)
              selectedTextColor: agent.colors.text
              font.family: agent.family
              font.pixelSize: Style.font.iconLarge
              onAccepted: agent.answer()
              Keys.onPressed: function (event) {
                if (event.key !== Qt.Key_Escape) return
                agent.cancel()
                event.accepted = true
              }
            }

            // The empty field says whose password it is for, or how the
            // answer went; while PAM waits on the reader, what to do, or
            // that the finger did not match.
            Text {
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              visible: agent.byFinger || field.text.length === 0
              textFormat: Text.PlainText
              text: agent.byFinger ? (agent.missed ? "Not recognised" : "Touch the sensor")
                : agent.wrong ? "Wrong" : agent.checking ? "Checking..." : PolkitModel.passwordPrompt(agent.account)
              color: agent.ink
              opacity: agent.failing ? 1 : 0.36
              font.family: agent.family
              font.pixelSize: Style.font.iconLarge
              elide: Text.ElideRight
            }

            // The empty field's cursor, which the words above would cover.
            Rectangle {
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              width: Math.max(1, Style.space(2))
              height: Style.space(24)
              visible: field.visible && field.activeFocus && field.text.length === 0 && !agent.checking && !agent.wrong
              color: agent.ink
            }

            MouseArea {
              anchors.fill: parent
              acceptedButtons: Qt.LeftButton
              enabled: field.visible
              onClicked: field.forceActiveFocus()
            }
          }
        }
      }

      // What the request is for, on a tab above the card.
      Rectangle {
        anchors.horizontalCenter: card.horizontalCenter
        anchors.bottom: card.top
        anchors.bottomMargin: Style.space(10)
        width: Math.min(label.implicitWidth + Style.space(24), cardWindow.width - Style.gapsOut * 2)
        height: Style.space(28)
        radius: Style.cornerRadius
        color: agent.colors.background

        Text {
          id: label
          anchors.fill: parent
          anchors.leftMargin: Style.space(12)
          anchors.rightMargin: Style.space(12)
          horizontalAlignment: Text.AlignHCenter
          verticalAlignment: Text.AlignVCenter
          textFormat: Text.PlainText
          text: PolkitModel.requestLabel(agent.requestMessage)
          color: agent.colors.text
          font.family: agent.family
          font.pixelSize: Style.font.bodySmall
          elide: Text.ElideMiddle
        }
      }
    }
  }
}
