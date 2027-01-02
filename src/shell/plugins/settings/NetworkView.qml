import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Networking
import qs.Commons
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
  // The provider asked for, until it is set, and what nova-dns is to be told
  // once it is done with the one before.
  property string asked: ""
  property var next: []
  property string trouble: ""
  // Kept until it is done, when the page is left (README.md).
  readonly property bool changing: setter.running || next.length > 0

  title: link.type === "ethernet" ? "Wired connection" : "Connection"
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
  // DNS changed in the terminal comes with no word.
  readonly property bool front: Window.active
  property bool away: false
  onFrontChanged: {
    if (front && away) read()
    away = !front
  }

  function read() {
    status.running = true
    asker.running = true
  }

  function set(provider, servers) {
    trouble = ""
    asked = provider
    next = [provider].concat(servers || [])
    apply()
  }
  function apply() {
    if (setter.running) return
    if (next.length === 0) {
      asked = ""
      return read()
    }
    setter.command = ["nova-dns"].concat(next)
    setter.running = true
    next = []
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
      if (code === 0) root.provider = command[1]
      else if (root.next.length === 0) root.trouble = Util.failureText(complaint.text, "DNS could not be changed. Try again.")
    }
    onRunningChanged: if (!running) Qt.callLater(root.apply)
  }

  Fact {
    label: "IP address"
    value: root.link.ip || ""
    PanelActionButton {
      anchors.verticalCenter: parent.verticalCenter
      iconText: copied.running ? "\u{F012C}" : "\u{F018F}"
      tooltipText: "Copy"
      tabStop: true
      onClicked: {
        Quickshell.execDetached(["wl-copy", "--", root.link.ip])
        copied.restart()
      }
      Timer { id: copied; interval: 1500 }
    }
  }
  Fact {
    label: "Router"
    value: root.link.gateway || ""
  }
  ListRow {
    label: "DNS"
    // Known by its name, but for one of their own.
    detail: root.provider === "Custom" ? root.link.dns || "" : ""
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
  footer: Failure { text: root.trouble }

  Sheet {
    id: sheet
    parent: root.overlayParent
    z: 100
    title: "DNS servers"
    first: field
    readonly property var servers: field.text.trim().split(/[\s,]+/).filter(Boolean)

    function open() {
      field.text = root.provider === "Custom" ? root.link.dns || "" : ""
      opened = true
    }
    function save() {
      if (!saving.enabled) return
      opened = false
      root.set("Custom", servers)
    }
    onCanceled: opened = false
    onAccepted: save()

    TextField {
      id: field
      width: parent.width
      placeholderText: "1.1.1.1 2606:4700:4700::1111"
      Accessible.name: "DNS servers"
    }
    Caption {
      width: parent.width
      text: sheet.servers.length > 4 ? "Four at most." : "One to four addresses, with a space between."
    }
    actions: [
      Button { text: "Cancel"; bordered: true; tabStop: true; onClicked: sheet.opened = false },
      Button {
        id: saving
        text: "Save"
        primary: true
        tabStop: true
        enabled: sheet.servers.length >= 1 && sheet.servers.length <= 4 && sheet.servers.every(one => /^[0-9a-f.:]+$/i.test(one))
        onClicked: sheet.save()
      }
    ]
  }
}
