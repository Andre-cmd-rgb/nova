import QtQuick
import Quickshell
import Quickshell.Networking
import "plugins/settings"

// Settings' Wi-Fi page joining networks: the real WifiView, given a
// stand-in for NetworkManager's radio and its networks (its <networking>),
// so that no NetworkManager is reached. What is checked: a network that
// takes a passphrase asks for one here when its saved one fails; an
// enterprise network, known or not, never does, as a password alone would
// never join it: its row sends it to the bar's Wi-Fi menu, which asks for
// an identity too and checks the server.
ShellRoot {
  id: test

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
    function forget() {}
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
  }

  property WifiView view: WifiView { networking: networking; details: false }

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    check(ok, what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  function rowOf(ssid) {
    return view.rows.find(row => row.ssid === ssid)
  }

  // A join of <network>'s row that fails with <reason>: where the page asks,
  // and what the row says.
  function failed(network, reason) {
    view.join(rowOf(network.name))
    network.connectionFailed(reason)
    return [view.askingSsid, view.failedSsid, view.failure]
  }

  Component.onCompleted: Qt.callLater(run)

  function run() {
    same(["corp", "lab", "home", "eduroam"].map(name => !!rowOf(name) && rowOf(name).enterprise), [true, true, false, true], "the rows: which are enterprise ones, WPA3's 192-bit mode among them")

    same(failed(home, ConnectionFailReason.NoSecrets), ["home", "home", "Passphrase required"], "a known network's passphrase failed: the page asks for it again")
    same([home.connects, home.psks], [1, 0], "its saved one tried first")
    view.askingSsid = ""

    same(failed(corp, ConnectionFailReason.NoSecrets), ["", "corp", view.toTheMenu], "a known enterprise network's saved secrets failed: no passphrase asked, the bar's Wi-Fi menu named")
    same(failed(corp, ConnectionFailReason.WifiAuthTimeout), ["", "corp", view.toTheMenu], "and so when they timed out")
    same(failed(lab, ConnectionFailReason.NoSecrets), ["", "lab", view.toTheMenu], "and so for WPA3 Enterprise")
    same([corp.connects, corp.psks, lab.psks], [2, 0, 0], "its saved profile tried, never a passphrase alone")
    same(failed(corp, ConnectionFailReason.WifiNetworkLost), ["", "corp", "Network lost"], "a known enterprise network lost: said as for any other")

    view.join(rowOf("eduroam"))
    same([view.askingSsid, view.failure, eduroam.connects], ["", view.toTheMenu, 0], "an enterprise network not known: the bar's Wi-Fi menu named, nothing joined")

    console.log("DONE")
    Qt.quit()
  }
}
