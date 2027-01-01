import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// What a row asks for under it: a password, and with it the name of a hidden
// network, or who signs in to a WPA Enterprise one. Return goes on to the next
// field and from the last one joins; the fields keep what was typed while the
// join runs, so that a wrong password is put right and tried again at once.
Column {
  id: form

  // "password", "enterprise" or "hidden".
  property string kind: "password"
  // What its button does, in a word.
  property string verb: "Join"
  property bool busy: false
  // What its password is called; another one is asked for from the start.
  property string secret: "Password"
  onSecretChanged: passwordField.clear()
  // Who signs in, to begin with.
  property string identity: ""
  property bool asksDomain: false
  property string note: ""
  property bool offersUnchecked: false
  // Where the row's words begin.
  property real indent: 0

  // What was typed: { name, identity, domain, password, checked }.
  signal submitted(var typed)
  // Escape: never mind.
  signal dismissed()

  // A secret that was not taken: a shake of the head, and the field's text
  // selected, to be typed over.
  function refuse() {
    shake.restart()
    const at = asksDomain && offersUnchecked && domainField.visible ? domainField : passwordField
    at.forceActiveFocus()
    at.selectAll()
  }

  function _submit(checked) {
    if (busy) return
    // One pasted may bring the end of its line.
    for (const field of [nameField, identityField, domainField, passwordField]) {
      if (/[\r\n]/.test(field.text)) field.text = field.text.replace(/[\r\n]/g, "")
    }
    const empty = [nameField, identityField, passwordField].find(field => field.visible && !field.optional && field.text.trim() === "")
    if (empty) return empty.forceActiveFocus()
    submitted({ name: nameField.text, identity: identityField.text, domain: domainField.visible ? domainField.text : "",
      password: passwordField.text, checked: checked })
  }

  Keys.onEscapePressed: dismissed()

  readonly property color _ink: Commons.Color.popups.text

  spacing: Style.space(6)
  topPadding: Style.space(2)
  bottomPadding: Style.space(8)
  leftPadding: indent
  rightPadding: Style.space(6)
  readonly property real _room: width - leftPadding - rightPadding

  property real _off: 0
  transform: Translate { x: form._off }
  Shake { id: shake; target: form; property: "_off" }

  Component.onCompleted: {
    // Once, and not bound: a join makes the network a profile, whose identity
    // is a stand-in until it has joined, and which goes where it has not.
    identityField.text = identity
    Qt.callLater(() => (kind === "hidden" ? nameField : kind === "enterprise" && identity === "" ? identityField : passwordField).forceActiveFocus())
  }
  onAsksDomainChanged: if (asksDomain) Qt.callLater(() => domainField.forceActiveFocus())

  component Field: TextField {
    property bool optional: false
    property Item next: null
    width: form._room
    readOnly: form.busy
    tint: form._ink
    paper: Commons.Color.popups.background
    padX: Style.spacing.controlGap
    padY: Style.spacing.controlPaddingY
    Accessible.name: placeholderText
    onAccepted: next ? next.forceActiveFocus() : form._submit(true)
  }

  Field {
    id: nameField
    visible: form.kind === "hidden"
    placeholderText: "Network name"
    next: passwordField
  }

  Field {
    id: identityField
    visible: form.kind === "enterprise"
    placeholderText: "User name, such as name@school.edu"
    next: domainField.visible ? domainField : passwordField
  }

  Field {
    id: domainField
    visible: form.kind === "enterprise" && form.asksDomain
    placeholderText: "Server's domain, such as school.edu"
    next: passwordField.text === "" ? passwordField : null
  }

  Row {
    spacing: Style.space(4)

    Field {
      id: passwordField
      property bool seen: false
      width: form._room - 2 * (eye.width + parent.spacing)
      echoMode: seen ? TextInput.Normal : TextInput.Password
      // Shown, it is a password still, and no keyboard is to learn it.
      inputMethodHints: Qt.ImhSensitiveData | Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase
      optional: form.kind === "hidden"
      placeholderText: optional ? "Password, if it has one" : form.secret
    }

    PanelActionButton {
      id: eye
      anchors.verticalCenter: parent.verticalCenter
      iconText: passwordField.seen ? "󰈉" : "󰈈"
      tooltipText: passwordField.seen ? "Hide password" : "Show password"
      foreground: form._ink
      tabStop: true
      hasCursor: activeFocus
      onClicked: passwordField.seen = !passwordField.seen
      Accessible.role: Accessible.Button
      Accessible.name: tooltipText
    }

    PanelActionButton {
      anchors.verticalCenter: parent.verticalCenter
      enabled: !form.busy
      iconText: "󰄬"
      tooltipText: form.verb
      foreground: form._ink
      tabStop: true
      hasCursor: activeFocus
      onClicked: form._submit(true)
      Accessible.role: Accessible.Button
      Accessible.name: tooltipText
    }
  }

  Text {
    visible: form.note !== ""
    width: form._room
    textFormat: Text.PlainText
    wrapMode: Text.WordWrap
    text: form.note
    color: Commons.Color.quieter(form._ink, Commons.Color.popups.background, 0.71)
    font { family: Style.font.family; pixelSize: Style.font.bodySmall }
  }

  Button {
    visible: form.offersUnchecked && !form.busy
    text: "Join without checking"
    bordered: true
    tabStop: true
    foreground: form._ink
    fontSize: Style.font.bodySmall
    onClicked: form._submit(false)
  }
}
