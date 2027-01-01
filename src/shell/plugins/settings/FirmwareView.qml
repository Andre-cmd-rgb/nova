import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// The updates of the computer's own firmware (fwupd's), under Software
// Update: there only while one waits, goes in or waits for a restart. They
// are looked for once after a start, and with Check Now; the looking and
// the installing are a unit's (nova-firmware-job), which outlives the page.
Section {
  id: root
  title: "FIRMWARE"

  property Item overlayParent: null
  // Whether there is a fwupd to ask.
  property bool monitor: true
  // The job's file. It says "checked" once it has looked since the start.
  property var job: ({})
  property string failure: ""
  // The update asked about, one that a restart finishes.
  property var asking: null
  readonly property var devices: job.devices || []
  readonly property bool busy: starter.running || job.running === true
  readonly property bool restart: job.reboot === true && !busy
  readonly property string error: failure || String(job.error || "")
  readonly property bool shown: devices.length > 0 || error !== "" || restart
  visible: shown

  function take(text) {
    try {
      const value = JSON.parse(text)
      if (value && Array.isArray(value.devices)) job = value
    } catch (none) {}
  }

  function start(words) {
    if (busy) return
    failure = ""
    starter.command = ["nova-firmware-job"].concat(words)
    starter.running = true
  }

  function check() {
    if (monitor) start(["check"])
  }

  function install(device) {
    asking = null
    start(["install", device.id])
  }

  Process {
    running: root.monitor
    command: ["nova-firmware-job", "status"]
    stdout: StdioCollector {
      onStreamFinished: {
        root.take(text)
        file.path = Quickshell.env("XDG_RUNTIME_DIR") + "/nova/firmware.json"
        if (root.job.checked !== true) root.check()
      }
    }
  }
  WatchedFile {
    id: file
    onLoaded: root.take(text())
  }
  Process {
    id: starter
    stderr: StdioCollector { id: complaint }
    onExited: code => {
      if (code !== 0 && command[1] === "install") root.failure = Util.failureText(complaint.text, "The firmware update could not be started.")
    }
  }

  Repeater {
    model: root.devices
    Block {
      id: row
      required property var modelData
      readonly property bool installing: modelData.status === "installing"
      Line {
        label: row.modelData.name
        detail: row.installing ? "Installing. Leave the computer on and plugged in."
          : row.modelData.status === "installed" ? "Installed " + row.modelData.version
          : row.modelData.current + " → " + row.modelData.version + (row.modelData.summary ? "\n" + row.modelData.summary : "")
        Button {
          visible: !row.installing && row.modelData.status !== "installed"
          text: row.modelData.status === "failed" ? "Try Again" : row.modelData.needsReboot ? "Install…" : "Install"
          enabled: !root.busy
          opacity: enabled ? 1 : 0.5
          bordered: true
          tabStop: true
          onClicked: {
            if (row.modelData.needsReboot) root.asking = row.modelData
            else root.install(row.modelData)
          }
        }
        Caption {
          visible: row.installing && row.modelData.progress > 0
          text: row.modelData.progress + " %"
        }
      }
      ProgressLine {
        visible: row.installing
        width: parent.width
        fraction: row.modelData.progress > 0 ? row.modelData.progress / 100 : -1
      }
    }
  }
  Line {
    visible: root.restart
    label: "Restart to finish"
    detail: "The screen may stay dark for a few minutes."
    Button {
      text: "Restart Now"
      bordered: true
      selected: true
      tabStop: true
      onClicked: Util.execArgv(["nova-system-reboot"])
    }
  }
  footer: Caption {
    width: parent.width
    visible: text !== ""
    text: root.error
    color: Commons.Color.urgent
  }

  SettingsSheet {
    parent: root.overlayParent
    anchors.fill: parent
    z: 100
    opened: root.asking !== null
    onCanceled: root.asking = null
    onOpenedChanged: if (opened) go.forceActiveFocus()
    Text {
      width: parent.width
      text: root.asking ? "Install " + root.asking.name + " " + root.asking.version + "?" : ""
      textFormat: Text.PlainText
      wrapMode: Text.WordWrap
      color: Commons.Color.foreground
      font.family: Style.font.family
      font.pixelSize: Style.font.title
    }
    Caption {
      width: parent.width
      text: "Plug in the charger first. A restart finishes it, and the computer must not be turned off before it is through."
    }
    Row {
      anchors.right: parent.right
      spacing: Style.space(8)
      Button { text: "Cancel"; bordered: true; tabStop: true; onClicked: root.asking = null }
      Button { id: go; text: "Install"; bordered: true; selected: true; tabStop: true; onClicked: root.install(root.asking) }
    }
  }
}
