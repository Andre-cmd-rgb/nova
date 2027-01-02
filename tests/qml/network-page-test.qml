// stub: bin/nova-network-status answers
// stub: bin/nova-dns answers
// stub: bin/wl-copy answers
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/settings" as Settings

// The connection in use, Wi-Fi or a cable: nothing without one, its address,
// and its DNS servers chosen from a list or typed in.
ShellRoot {
  id: root

  PageTest { id: test }

  FileView { id: status; path: Quickshell.env("HOME") + "/nova-network-status"; blockWrites: true; printErrors: false }
  FileView { id: dns; path: Quickshell.env("HOME") + "/nova-dns"; blockWrites: true; printErrors: false }
  FileView { id: calls; path: Quickshell.env("HOME") + "/stub-calls"; blockAllReads: true; printErrors: false }
  function called(line) {
    calls.reload()
    return (calls.text() || "").trim().split("\n").filter(one => one === line).length
  }

  QtObject {
    id: card
    property string name: "enp1s0"
    property bool connected: false
  }
  QtObject { id: networks; property var devices: ({ values: [card] }) }

  FloatingWindow {
    implicitWidth: 600
    implicitHeight: 600
    Item { id: over; anchors.fill: parent }
    Settings.NetworkView {
      id: page
      width: 560
      overlayParent: over
      networking: networks
    }
  }

  Component.onCompleted: Qt.callLater(() => test.when(() => called("nova-dns") === 1, "the page asks as it opens", connect))

  function connect() {
    test.same([page.visible, page.there], [false, false], "nothing shows without a connection")
    status.setText("iface\tenp1s0\ntype\tethernet\nip\t192.0.2.20\ngateway\t192.0.2.1\ndns\t192.0.2.1\n")
    dns.setText("DHCP\n")
    card.connected = true
    test.when(() => page.visible && page.provider === "DHCP", "a cable goes in", () => {
      test.same([page.title, test.rows(page).map(row => [row.label, row.detail])],
        ["Wired connection", [["IP address", "192.0.2.20"], ["Router", "192.0.2.1"], ["DNS", "192.0.2.1"]]], "its address, its router and its name servers")
      test.button(page, "Copy").clicked()
      test.when(() => called("wl-copy -- 192.0.2.20") === 1, "the address, copied", choose)
    })
  }

  function fast() {
    for (const one of ["Cloudflare", "Google", "DHCP"]) chooser().changed(one)
    test.when(() => page.asked === "", "three chosen in a moment", () => {
      test.same([called("nova-dns DHCP"), (calls.text() || "").trim().split("\n").filter(one => one.startsWith("nova-dns ")).pop()], [1, "nova-dns DHCP"], "end on the last")
      test.done()
    })
  }

  function chooser() {
    return test.all(page, item => item.options !== undefined && typeof item.changed === "function")[0]
  }

  function choose() {
    dns.setText("Cloudflare\n")
    chooser().changed("Cloudflare")
    test.same(chooser().value, "Cloudflare", "another provider shows at once")
    test.when(() => page.asked === "", "and is set", () => {
      test.same([called("nova-dns Cloudflare"), page.trouble], [1, ""], "by nova dns")
      chooser().changed("Custom")
      const field = test.all(over, item => item.echoMode !== undefined)[0]
      test.same([test.words(over)[0], field.text, test.button(over, "Save").enabled], ["DNS servers", "", false], "servers of one's own are typed in")
      field.text = "not a server"
      test.same(test.button(over, "Save").enabled, false, "addresses alone")
      field.text = "192.0.2.53, 2001:db8::53"
      test.button(over, "Save").clicked()
      test.when(() => called("nova-dns Custom 192.0.2.53 2001:db8::53") === 1 && page.asked === "", "and set", fast)
    })
  }
}
