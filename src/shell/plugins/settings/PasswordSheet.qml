import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Changes the account's password, and the login keyring's with it
// (src/account). The passwords go to the helper alone, and the fields are
// emptied as they do.
Sheet {
  id: root

  property alias currentPassword: current.text
  property alias newPassword: next.text
  property alias repeatedPassword: repeated.text
  property bool busy: false
  property string error: ""
  // What is left to do once it is changed, which the helper says.
  property string note: ""
  // The helper that makes the change; a test names one that is not there.
  property var helper: ["nova-password-change"]
  signal changed()

  function wipe() {
    current.clear()
    next.clear()
    repeated.clear()
  }

  function open() {
    if (busy) return
    wipe()
    error = ""
    note = ""
    opened = true
  }

  // Not while the change is being made: stopped halfway, nobody could say
  // which password the account and its keyring have.
  function cancel() {
    if (busy) return
    opened = false
    wipe()
  }

  function submit() {
    if (busy || !opened) return
    if (next.text !== repeated.text) {
      error = "The new passwords are not the same."
      next.clear()
      repeated.clear()
      next.forceActiveFocus()
      return
    }
    if (!current.text || !next.text) {
      error = "Enter all three passwords."
      return
    }
    error = ""
    busy = true
    changeProc.running = true
  }

  function finish(exitCode, output) {
    if (!busy) return
    busy = false
    wipe()
    let result = {}
    try { result = JSON.parse(output) } catch (none) {}
    if (exitCode === 0 && result.ok === true) {
      note = result.note || ""
      opened = note !== ""
      changed()
    } else {
      error = String(result.error || "The password could not be changed. Try again.")
      current.forceActiveFocus()
    }
  }

  title: note !== "" ? "Password changed" : "Change password"
  first: current
  onCanceled: cancel()
  // Return goes on to what is still to be typed.
  onAccepted: {
    const empty = [current, next, repeated].find(field => !field.text)
    if (note !== "") cancel()
    else if (empty) empty.forceActiveFocus()
    else submit()
  }
  Component.onDestruction: cancel()

  Process {
    id: changeProc
    command: root.helper
    stdinEnabled: true
    onStarted: {
      if (!root.busy) { running = false; return }
      write(current.text + "\0" + next.text + "\0" + repeated.text + "\0")
      root.wipe()
    }
    stdout: StdioCollector { id: result; waitForEnd: true }
    onExited: function (exitCode) { root.finish(exitCode, result.text) }
    // A helper that cannot start is never heard to exit, only to stop
    // running; after an exit, finish has already let the sheet go.
    onRunningChanged: if (!running) root.finish(-1, "")
  }

  Secret {
    id: current
    placeholderText: "Current password"
  }
  Secret {
    id: next
    placeholderText: "New password"
  }
  Secret {
    id: repeated
    placeholderText: "New password again"
  }
  Caption {
    width: parent.width
    visible: text !== ""
    text: root.busy ? "Changing…" : root.error || root.note
    color: root.error !== "" ? Commons.Color.urgent : Commons.Color.foreground
    Accessible.role: Accessible.AlertMessage
  }
  actions: [
    Button {
      text: root.note !== "" ? "Done" : "Cancel"
      bordered: true
      primary: root.note !== ""
      tabStop: true
      enabled: !root.busy
      onClicked: root.cancel()
    },
    Button {
      visible: root.note === ""
      text: "Change"
      primary: true
      tabStop: true
      enabled: !root.busy
      onClicked: root.submit()
    }
  ]

  // A password's field: dots for what is typed, shut while the change runs.
  component Secret: TextField {
    width: parent.width
    visible: root.note === ""
    echoMode: TextInput.Password
    enabled: !root.busy
    Accessible.name: placeholderText
  }
}
