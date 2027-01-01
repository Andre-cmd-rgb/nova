// stub: bin/nova-bluetooth-device ../network-stubs/nova-bluetooth-device
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/settings"

// Settings' Bluetooth page, given a stand-in for BlueZ: the devices by what
// they are to this computer, what is asked of nova-bluetooth-device and when
// it is over, and the scan while the page is open.
ShellRoot {
  id: root

  PageTest { id: test }

  component Device: QtObject {
    property string address
    property string name: ""
    property string deviceName: ""
    property bool connected: false
    property bool paired: false
    property bool batteryAvailable: false
    property real battery: 0
  }
  Device { id: buds; address: "AA:BB:CC:00:00:01"; deviceName: "Galaxy Buds"; connected: true; paired: true; batteryAvailable: true; battery: 0.734 }
  Device { id: mouse; address: "AA:BB:CC:00:00:02"; name: " Mouse "; paired: true }
  Device { id: speaker; address: "AA:BB:CC:00:00:03"; name: "Speaker" }
  Device { id: plain; address: "AA:BB:CC:00:00:04"; name: "AA-BB-CC-00-00-04" }
  Device { id: service; address: "AA:BB:CC:00:00:05"; name: "0000110b-0000-1000-8000-00805f9b34fb" }

  QtObject {
    id: radio
    property bool enabled: true
    property bool discovering: false
  }
  QtObject {
    id: blueZ
    property var defaultAdapter: radio
    property var devices: ({ values: [speaker, mouse, buds, null, plain, service] })
  }

  FileView { id: calls; path: Quickshell.env("HOME") + "/stub-calls"; blockAllReads: true; printErrors: false }
  function called() {
    calls.reload()
    return (calls.text() || "").trim()
  }

  Item { id: stage; width: 700; height: 900 }
  property int scans: 0
  BluetoothView {
    id: view
    parent: stage
    width: 560
    bluez: blueZ
    onDiscoveryStarted: root.scans++
  }

  function rows() {
    return test.rows(view).map(row => [row.label, row.detail, test.buttons(row)])
  }

  Component.onCompleted: Qt.callLater(() => {
    test.same(rows().slice(1), [["Galaxy Buds", "Connected, battery 73 %", ["Forget", "Disconnect"]], ["Mouse", "", ["Forget", "Connect"]], ["Speaker", "", ["Pair"]]],
      "the connected first, then the paired, then those nearby; none known only by an address or an id")
    test.when(() => radio.discovering, "it looks for more while the page is open", () => {
      test.same(scans, 1, "and says so, for Settings to end it")
      view.seen = false
      radio.discovering = false
      later.start()
    })
  })

  // Longer than a scan that ended is left.
  Timer {
    id: later
    interval: 1300
    onTriggered: {
      test.same(radio.discovering, false, "out of sight, it lets the radio be")
      view.seen = true
      test.when(() => radio.discovering, "and looks again once it is seen", root.pair)
    }
  }

  function pair() {
    test.button(test.row(view, "Speaker"), "Pair").clicked()
    test.button(test.row(view, "Speaker"), "Pair").clicked()
    test.same(test.row(view, "Speaker").detail, "Pairing…", "a pairing says so")
    test.when(() => test.row(view, "Speaker").detail !== "Pairing…", "it is asked for", () => {
      test.same(called(), "nova-bluetooth-device --quiet pair AA:BB:CC:00:00:03", "once")
      test.same(test.row(view, "Speaker").detail, "Could not pair. Put it in pairing mode and try again.", "one that did not go says why as soon as it is known")
      const row = test.row(view, "Mouse")
      speaker.paired = speaker.connected = true
      view.sync()
      test.same([view.mine, view.nearby, test.row(view, "Speaker").detail], [[buds.address, speaker.address, mouse.address], [], "Connected"], "connected after all, it says so")
      test.same(test.row(view, "Mouse") === row, true, "the other rows are not made again, which would take the keys from them")
      forget()
    })
  }

  function forget() {
    test.button(test.row(view, "Mouse"), "Forget").clicked()
    mouse.paired = false
    test.same(test.row(view, "Mouse").detail, "Forgetting…", "one is being forgotten")
    test.when(() => test.row(view, "Mouse").detail === "", "and is", () => {
      test.same(view.nearby, [mouse.address], "nearby again")
      radio.enabled = false
      test.same(test.labels(view), ["Bluetooth"], "with the radio off, its switch alone")
      test.done()
    })
  }
}
