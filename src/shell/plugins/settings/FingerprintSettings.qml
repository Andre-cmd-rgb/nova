import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Fingerprints.js" as Fingerprints

// The fingers that open the lock screen, in Settings' Lock Screen. They open
// nothing else: sudo's and polkit's files are not Nova's to change.
Section {
  id: root
  title: "FINGERPRINT"

  property Item overlayParent: null
  property var enrolled: []
  // -1 until the reader has answered.
  property int stages: -1
  property string removing: ""
  property string error: ""

  onVisibleChanged: if (visible) read()
  Component.onCompleted: if (visible) read()

  function read() {
    if (visible && !reader.running) reader.running = true
  }

  function remove() {
    error = ""
    remover.command = ["sh", "-c", 'exec fprintd-delete "$(id -un)" -f "$1"', "fingerprint", removing]
    removing = ""
    remover.running = true
  }

  Process {
    id: reader
    command: ["sh", "-c", Fingerprints.READ]
    environment: ({ LC_ALL: "C" })
    stdout: StdioCollector {
      onStreamFinished: {
        root.enrolled = Fingerprints.enrolled(text)
        root.stages = Fingerprints.stages(text)
        if (root.stages < 0) root.error = "The fingerprint reader does not answer."
      }
    }
  }
  Process {
    id: remover
    onExited: code => {
      if (code !== 0) root.error = "The fingerprint could not be removed."
      root.read()
    }
  }

  Repeater {
    model: root.enrolled
    Line {
      id: row
      required property string modelData
      label: Fingerprints.label(modelData)
      Button {
        text: "Remove…"
        bordered: true
        tabStop: true
        enabled: !remover.running
        opacity: enabled ? 1 : 0.5
        onClicked: root.removing = row.modelData
      }
    }
  }
  Line {
    label: root.enrolled.length > 0 ? "Another finger" : "Unlock with your fingerprint"
    detail: root.enrolled.length > 0 ? "" : "The lock screen alone: installing and sudo still ask for the password"
    Button {
      text: root.enrolled.length > 0 ? "Add…" : "Set Up…"
      bordered: true
      tabStop: true
      enabled: root.stages >= 0 && enrollment.available.length > 0
      opacity: enabled ? 1 : 0.5
      onClicked: enrollment.open()
    }
  }
  footer: Caption {
    width: parent.width
    visible: text !== ""
    text: root.error
    color: Commons.Color.urgent
  }

  FingerprintSheet {
    id: enrollment
    parent: root.overlayParent
    anchors.fill: parent
    z: 100
    stages: Math.max(0, root.stages)
    enrolled: root.enrolled
    onSaved: root.read()
  }

  SettingsSheet {
    parent: root.overlayParent
    anchors.fill: parent
    z: 100
    opened: root.removing !== ""
    onOpenedChanged: if (opened) keep.forceActiveFocus()
    onCanceled: root.removing = ""
    Text {
      width: parent.width
      text: "Remove " + Fingerprints.label(root.removing).toLowerCase() + "?"
      textFormat: Text.PlainText
      wrapMode: Text.WordWrap
      color: Commons.Color.foreground
      font.family: Style.font.family
      font.pixelSize: Style.font.title
    }
    Row {
      anchors.right: parent.right
      spacing: Style.space(8)
      Button { id: keep; text: "Cancel"; bordered: true; tabStop: true; onClicked: root.removing = "" }
      Button { text: "Remove"; bordered: true; tabStop: true; onClicked: root.remove() }
    }
  }
}
