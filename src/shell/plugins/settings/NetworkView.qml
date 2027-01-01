import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Networking
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// The connection the computer is online through, Wi-Fi or a cable
// (nova-network-status): its address, its router, and who answers DNS there
// (nova-dns), which is a setting of the connection's own.
Section {
  id: root

  property Item overlayParent: null
  property var networking: Networking

  // {iface, type, ip, gateway, dns}; {} while there is no connection.
  property var link: ({})
  property string provider: ""
  // The provider asked for, until it is set.
  property string asked: ""
  property string trouble: ""

  title: link.type === "ethernet" ? "WIRED CONNECTION" : "CONNECTION"
  // Not `visible`, which is false for as long as what holds this is hidden.
  readonly property bool there: !!link.type
  visible: there

  readonly property var providers: [
    { value: "DHCP", label: "Automatic" },
    { value: "Cloudflare", label: "Cloudflare" },
    { value: "Google", label: "Google" },
    { value: "Custom", label: "Other…" }
  ]

  // NetworkManager says when a connection comes or goes; its addresses are
  // there a moment later.
  readonly property string connections: (networking.devices ? networking.devices.values : [])
    .map(device => device ? device.name + device.connected : "").join(" ")
  onConnectionsChanged: settling.restart()
  Timer { id: settling; interval: 800; onTriggered: root.read() }

  Component.onCompleted: read()

  function read() {
    status.running = true
    asker.running = true
  }

  function set(provider, servers) {
    if (setter.running) return
    trouble = ""
    asked = provider
    setter.command = ["nova-dns", provider].concat(servers || [])
    setter.running = true
  }

  Process {
    id: status
    command: ["nova-network-status", "--verbose"]
    stdout: StdioCollector {
      onStreamFinished: {
        const link = {}
        for (const line of text.split("\n")) {
          const at = line.indexOf("\t")
          if (at > 0) link[line.slice(0, at)] = line.slice(at + 1).trim()
        }
        root.link = link
      }
    }
  }
  Process {
    id: asker
    command: ["nova-dns"]
    stdout: StdioCollector { onStreamFinished: root.provider = text.trim() }
  }
  Process {
    id: setter
    stderr: StdioCollector { id: complaint }
    onExited: code => {
      if (code === 0) root.provider = root.asked
      else root.trouble = Util.failureText(complaint.text, "DNS could not be changed.")
    }
    onRunningChanged: {
      if (running) return
      root.asked = ""
      root.read()
    }
  }

  Line {
    label: "IP address"
    detail: root.link.ip || ""
    Button {
      text: "Copy"
      bordered: true
      tabStop: true
      visible: !!root.link.ip
      onClicked: Quickshell.execDetached(["wl-copy", "--", root.link.ip])
    }
  }
  Line {
    visible: !!root.link.gateway
    label: "Router"
    detail: root.link.gateway || ""
  }
  Line {
    label: "DNS"
    detail: root.link.dns || ""
    Dropdown {
      width: Style.space(150)
      options: root.providers
      value: root.asked || root.provider
      onChanged: value => {
        if (value === "Custom") sheet.open()
        else if (value !== root.provider) root.set(value)
      }
    }
  }
  footer: Caption {
    width: parent.width
    visible: text !== ""
    text: root.trouble
    color: Commons.Color.urgent
  }

  SettingsSheet {
    id: sheet
    parent: root.overlayParent
    anchors.fill: parent
    z: 100
    readonly property var servers: field.text.trim().split(/[\s,]+/).filter(Boolean)

    function open() {
      field.text = root.provider === "Custom" ? root.link.dns || "" : ""
      opened = true
      field.forceActiveFocus()
    }
    function save() {
      if (!saving.enabled) return
      opened = false
      root.set("Custom", servers)
    }
    onCanceled: opened = false

    Text {
      width: parent.width
      text: "DNS Servers"
      textFormat: Text.PlainText
      color: Commons.Color.foreground
      font.family: Style.font.family
      font.pixelSize: Style.font.title
    }
    TextField {
      id: field
      width: parent.width
      placeholderText: "1.1.1.1 2606:4700:4700::1111"
      Accessible.name: "DNS servers"
      onAccepted: sheet.save()
    }
    Caption {
      width: parent.width
      text: sheet.servers.length > 4 ? "Four at most." : "One to four addresses, with a space between."
    }
    Row {
      anchors.right: parent.right
      spacing: Style.space(8)
      Button { text: "Cancel"; bordered: true; tabStop: true; onClicked: sheet.opened = false }
      Button {
        id: saving
        text: "Save"
        bordered: true
        selected: true
        tabStop: true
        enabled: sheet.servers.length >= 1 && sheet.servers.length <= 4 && sheet.servers.every(one => /^[0-9a-f.:]+$/i.test(one))
        opacity: enabled ? 1 : 0.5
        onClicked: sheet.save()
      }
    }
  }
}
