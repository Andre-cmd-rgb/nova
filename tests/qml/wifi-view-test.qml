import QtQuick
import Quickshell
import Quickshell.Networking
import "lib"
import "plugins/settings"

// Settings' Wi-Fi page joining networks: the real WifiView, given a
// stand-in for NetworkManager's radio and its networks (its <networking>).
// A network that takes a passphrase asks for one here when its saved one
// fails; an enterprise network never does, as a password alone would never
// join it: its row sends it to the bar's Wi-Fi menu, which asks for an
// identity too and checks the server.
ShellRoot {
  id: root

  PageTest { id: test }

  // A network as Quickshell.Networking gives one; the test says how a
  // connect ends.
  component FakeNetwork: QtObject {
    property string name: ""
    property bool connected: false
    property bool known: false
    property bool stateChanging: false
    property real signalStrength: 0.5
    property int security: WifiSecurityType.Wpa2Psk
    property int connects: 0
    property int psks: 0
    signal connectionFailed(int reason)
    function connect() { connects++ }
    function connectWithPsk(psk) { psks++ }
    function disconnect() {}
    function forget() { known = false }
  }

  FakeNetwork { id: corp; name: "corp"; known: true; security: WifiSecurityType.Wpa2Eap; signalStrength: 0.9 }
  FakeNetwork { id: lab; name: "lab"; known: true; security: WifiSecurityType.Wpa3SuiteB192; signalStrength: 0.8 }
  FakeNetwork { id: home; name: "home"; known: true; signalStrength: 0.7 }
  FakeNetwork { id: eduroam; name: "eduroam"; security: WifiSecurityType.Wpa2Eap; signalStrength: 0.6 }

  QtObject {
    id: radio
    property string name: "wlp9s0"
    property int type: DeviceType.Wifi
    property bool connected: false
    property bool scannerEnabled: false
    property var networks: ({ values: [corp, lab, home, eduroam] })
  }

  QtObject {
    id: networking
    property var devices: ({ values: [radio] })
    property bool wifiEnabled: true
    property bool wifiHardwareEnabled: true
    property int backend: NetworkBackendType.NetworkManager
  }

  Item { id: stage; width: 700; height: 900 }
  WifiView { id: view; parent: stage; width: 560; overlayParent: stage; networking: networking; details: false }

  // A join of <network>'s row that fails with <reason>: where the page asks,
  // and what the row says.
  function failed(network, reason) {
    view.join(network.name)
    network.connectionFailed(reason)
    return [view.askingSsid, view.failedSsid, view.failure]
  }

  Component.onCompleted: Qt.callLater(run)

  function run() {
    const scans = [true, false, true].map(seen => {
      view.seen = seen
      return radio.scannerEnabled
    })
    test.same(scans, [true, false, true], "the radio looks around only while the page is seen")

    test.same(["corp", "lab", "home", "eduroam"].map(name => !!view.rows[name] && view.rows[name].enterprise), [true, true, false, true], "the rows: which are enterprise ones, WPA3's 192-bit mode among them")

    test.same(failed(home, ConnectionFailReason.NoSecrets), ["home", "home", "Password needed"], "a known network's passphrase failed: the page asks for it again")
    test.same([home.connects, home.psks], [1, 0], "its saved one tried first")
    view.askingSsid = ""

    test.same(failed(corp, ConnectionFailReason.NoSecrets), ["", "corp", view.toTheMenu], "a known enterprise network's saved secrets failed: no passphrase asked, the bar's Wi-Fi menu named")
    test.same(failed(corp, ConnectionFailReason.WifiAuthTimeout), ["", "corp", view.toTheMenu], "and so when they timed out")
    test.same(failed(lab, ConnectionFailReason.NoSecrets), ["", "lab", view.toTheMenu], "and so for WPA3 Enterprise")
    test.same([corp.connects, corp.psks, lab.psks], [2, 0, 0], "its saved profile tried, never a passphrase alone")
    test.same(failed(corp, ConnectionFailReason.WifiNetworkLost), ["", "corp", "Out of reach"], "a known enterprise network lost: said as for any other")

    view.join("eduroam")
    test.same([view.askingSsid, view.failure, eduroam.connects], ["", view.toTheMenu, 0], "an enterprise network not known: the bar's Wi-Fi menu named, nothing joined")

    test.same([test.labels(view), test.buttons(test.row(view, "home"))], [["Wi-Fi", "corp", "lab", "home", "eduroam"], ["Forget", "Join"]], "the page: the radio, the known networks, the others")
    home.known = false
    view.sync()
    test.same([view.known, view.others], [["corp", "lab"], ["home", "eduroam"]], "one forgotten goes to the others")
    test.button(test.row(view, "home"), "Join").clicked()
    const field = test.all(stage, item => item.echoMode !== undefined)[0]
    const sheet = test.all(stage, item => item.accepted !== undefined && item.opened)[0]
    test.same([test.words(stage).indexOf("Password for home") >= 0, field.focus, home.connects], [true, true, 1], "a network that is new asks for its password at once")
    field.text = "horse"
    sheet.accepted()
    test.same([home.psks, test.words(stage).indexOf("At least 8 characters") >= 0], [0, true], "one too short to be any is not tried")

    const row = test.row(view, "eduroam")
    field.text = "wrong horse"
    sheet.accepted()
    home.known = true
    view.sync()
    test.button(stage, "Cancel").clicked()
    view.sync()
    test.same([view.askingSsid, view.busyKind, home.known, test.row(view, "home").detail], ["", "", false, ""], "put away while it joins, nothing waits and the network is as new as before")
    test.button(test.row(view, "home"), "Join").clicked()
    test.same(test.row(view, "eduroam") === row, true, "the rows that stay are not made again, which would take the keys from them")

    home.psks = 0
    field.text = "correct horse"
    sheet.accepted()
    test.same([home.psks, field.enabled, test.words(stage).indexOf("Connecting…") >= 0], [1, false, true], "which goes to it, and the sheet waits")
    home.connectionFailed(ConnectionFailReason.NoSecrets)
    test.same([view.askingSsid, field.enabled, field.selectionEnd - field.selectionStart], ["home", true, 13], "a wrong one is there to type over")
    sheet.accepted()
    home.connected = true
    home.known = true
    view.sync()
    test.same([view.askingSsid, view.current, test.buttons(test.row(view, "home"))], ["", ["home"], ["Disconnect"]], "joined: the sheet is gone and it is the one in use")

    networking.wifiEnabled = false
    test.same(test.labels(view), ["Wi-Fi"], "with the radio off, its switch alone")
    networking.wifiEnabled = true
    networking.wifiHardwareEnabled = false
    const radioRow = test.row(view, "Wi-Fi")
    test.same([test.labels(view), radioRow.checked, radioRow.enabled, radioRow.detail], [["Wi-Fi"], false, false, "Wi-Fi is turned off by a switch or a key on this computer."], "turned off by a key, which the switch cannot undo, it says so")
    networking.wifiHardwareEnabled = true
    networking.backend = NetworkBackendType.None
    test.same([test.labels(view), radioRow.enabled, /^NetworkManager is not running/.test(radioRow.detail)], [["Wi-Fi"], false, true], "and without NetworkManager")
    test.done()
  }
}
