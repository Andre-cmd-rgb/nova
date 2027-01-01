import QtQuick
import Quickshell
import "Commons/Wifi.js" as Wifi

// Wi-Fi networks as the bar's Wi-Fi menu and Settings' Wi-Fi page both show
// them (Commons/Wifi.js): which are listed and in what order, their bars,
// which take a secret and which an identity too, when an action is over,
// and what a row says.
ShellRoot {
  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  // JSON leaves out what is undefined, and so does the test's answer.
  function same(one, other) {
    return JSON.stringify(one === undefined ? null : one) === JSON.stringify(other)
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function run() {
    check(Wifi.signalOf({ signalStrength: 0.734 }) === 73 && Wifi.signalOf({ signalStrength: 1 }) === 100 && Wifi.signalOf({}) === 0, "a network's signal out of 100")
    check(same([0, 1, 20, 21, 40, 41, 60, 61, 80, 81, 100, 150, -5].map(s => Wifi.signalGlyph(s)), ["󰤯","󰤯","󰤯","󰤟","󰤟","󰤢","󰤢","󰤥","󰤥","󰤨","󰤨","󰤨","󰤯"]), "Wi-Fi bars by the fifth")
    check(same(Wifi.networkRow({ connected: 1, known: 0, name: "Home", signalStrength: 0.734, security: 3 }), {"connected":true,"known":false,"ssid":"Home","signal":73,"security":3}), "a network's row")
    check(same([Wifi.networkRow({}), Wifi.networkRow(null)], [{"connected":false,"known":false,"ssid":"","signal":0},null]), "of one that says nothing, and of none")
    check(same(Wifi.sortRows([{ ssid: "a", connected: false, known: false, signal: 90 }, { ssid: "b", connected: false, known: true, signal: 20 }, { ssid: "c", connected: true, known: true, signal: 10 }, { ssid: "d", connected: false, known: true, signal: 70 }, { ssid: "e", connected: false, known: false, signal: 95 }]).map(r => r.ssid), ["c","d","b","e","a"]), "the rows in order")
    const street = Array.from({ length: 20 }, (_, i) => ({ ssid: "Flat " + (10 + 7 * i % 20), connected: false, known: false, signal: 30 }))
    check(same(Wifi.sortRows(street).map(r => r.ssid), street.map(r => r.ssid).sort()), "those as strong as each other by name")
    check(same([Wifi.asksForSecret(0, 0, 9), Wifi.asksForSecret(9, 0, 9), Wifi.asksForSecret(3, 0, 9)], [false,false,true]), "what asks for a secret")
    check(same([1, 2, 3, 4, 5, 6].map(r => Wifi.failureText(r, true, { NoSecrets: 1, WifiAuthTimeout: 2, WifiNetworkLost: 3, WifiClientDisconnected: 4, WifiClientFailed: 5 })), ["Password needed","Wrong password","Out of reach","Disconnected","Could not connect","Could not connect"]), "a failure's words")
    const types = { Wpa3SuiteB192: 0, Sae: 1, Wpa2Eap: 2, Wpa2Psk: 3, WpaEap: 4, WpaPsk: 5, Owe: 9 }
    check(same([0, 1, 2, 3, 4, 5, 9].map(security => Wifi.isEnterprise(security, types)), [true, false, true, false, true, false, false]), "the enterprise networks: WPA and WPA2 Enterprise, and WPA3 Enterprise's 192-bit mode")
    check(same([1, 2, 3].map(r => Wifi.failureText(r, false, { NoSecrets: 1, WifiAuthTimeout: 2, WifiNetworkLost: 3, WifiClientDisconnected: 4, WifiClientFailed: 5 })), ["Could not connect","Could not connect","Out of reach"]), "on an open network")
    check(same([1, 2, 3].map(r => Wifi.asksAgain(r, true, { NoSecrets: 1, WifiAuthTimeout: 2, WifiNetworkLost: 3, WifiClientDisconnected: 4, WifiClientFailed: 5 })).concat([Wifi.asksAgain(1, false, { NoSecrets: 1, WifiAuthTimeout: 2, WifiNetworkLost: 3, WifiClientDisconnected: 4, WifiClientFailed: 5 })]), [true,true,false,false]), "asked again")
    check(same([Wifi.UNDERWAY, Wifi.TIMED_OUT], [{"connect":"Connecting…","disconnect":"Disconnecting…","forget":"Forgetting…"},{"connect":"Took too long to connect","disconnect":"Took too long to disconnect","forget":"Took too long to forget"}]), "what a row says meanwhile")
    check(same(Wifi.rows([{ name: "Cafe", signalStrength: 0.9, security: 0 }, null, { name: "", signalStrength: 0.95 }, { name: "Home", known: true, signalStrength: 0.4, security: 3 }, { signalStrength: 0.8 }]).map(r => r.ssid), ["Home","Cafe"]),
      "the networks in reach as rows, in order; none for a hidden one, which has no name to join it by")
    check(same([Wifi.rows(null), Wifi.rows(undefined), Wifi.rows([])], [[],[],[]]), "and none for no networks")
    check(same([
      Wifi.arrived("connect", { connected: true }), Wifi.arrived("connect", { connected: false }),
      Wifi.arrived("disconnect", { connected: false, stateChanging: false }), Wifi.arrived("disconnect", { connected: false, stateChanging: true }), Wifi.arrived("disconnect", { connected: true }),
      Wifi.arrived("forget", { known: false, stateChanging: false }), Wifi.arrived("forget", { known: false, stateChanging: true }), Wifi.arrived("forget", { known: true }),
      Wifi.arrived("connect", null), Wifi.arrived("forget", undefined)
    ], [true,false,true,false,false,true,false,false,true,true]), "an action is over once its network is where it was sent, or gone")
    check(Wifi.PATIENCE > 25000, "an action waits longer than NetworkManager takes to give up on a wrong passphrase")

    console.log("DONE")
    Qt.quit()
  }
}
