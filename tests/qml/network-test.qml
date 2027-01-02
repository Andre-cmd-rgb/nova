import QtQuick
import Quickshell
import "plugins/panels/network/Model.js" as Model
import "plugins/panels/network/Rows.js" as Rows

// The network menu's rules (Model.js), and how a list that changes by itself
// keeps its rows in place (Rows.js). The menu itself is
// network-panel-test.qml's.
ShellRoot {
  function check(what, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + what + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function link(more) {
    return Object.assign({ service: true, radio: true, port: true, wired: false, blocked: false, on: true, joined: false, portal: false }, more)
  }

  function run() {
    // The link.
    const idle = { type: 2, connected: false }, used = { type: 2, connected: true }
    check("the device in use comes before an idle one", [Model.deviceOf([idle, null, used], 2) === used, Model.deviceOf([idle], 2) === idle, Model.deviceOf(null, 2)], [true, true, null])
    check("the bar's icon: a cable, bars, or none", [Model.linkGlyph(true, 20), Model.linkGlyph(false, 90), Model.linkGlyph(false, -1)], ["󰈀", "󰤨", "󰤮"])
    check("the menu is called after what there is", [link({}), link({ radio: false }), link({ radio: false, port: false })].map(Model.title), ["Wi-Fi", "Ethernet", "Network"])
    check("the line under it", [link({ service: false }), link({ wired: true }), link({ wired: true, radio: false }), link({ on: false }), link({ blocked: true }), link({ joined: true }), link({ joined: true, portal: true }), link({})].map(Model.note),
      ["Not available", "Using Ethernet", "Connected", "Turned off", "Turned off", "Connected", "Sign in required", "Not connected"])
    check("with nothing to list, what to do", [link({}), link({ on: false }), link({ radio: false }), link({ radio: false, port: false })].map(one => Model.emptyText(one, 0)),
      ["Looking for networks…", "Turn on Wi-Fi to see the networks around you.", "", "This computer has no network device."])
    check("a switch of the computer's, and NetworkManager not there, come first",
      [/switch or a key/.test(Model.emptyText(link({ blocked: true, on: false }), 0)), /NetworkManager is not running/.test(Model.emptyText(link({ service: false }), 0))], [true, true])
    check("with networks to list, no more words", Model.emptyText(link({}), 3), "")

    // By https alone, as a browser has it for these, no network can answer.
    check("the sign-in page is one a browser opens without https", /^http:\/\/(?!.*(archlinux|gnome)\.org)/.test(Model.PORTAL_PAGE), true)

    // Signal.
    check("bars at an edge stay as they are", [Model.steady(39, 41), Model.steady(39, 47), Model.steady(61, 59), Model.steady(61, 54)], [39, 47, 61, 54])
    check("a signal seen first, or gone, is taken at once", [Model.steady(undefined, 41), Model.steady(-1, 20), Model.steady(80, -1)], [41, 20, -1])

    // Passwords.
    check("a WPA password's length", ["1234567", "12345678", "à".repeat(4), "a".repeat(63), "a".repeat(64), "z".repeat(64)].map(one => Model.passwordFault(one, false)),
      ["At least 8 characters", "", "", "", "", "At most 63 characters"])
    check("WPA3's has any", Model.passwordFault("abc", true), "")
    const reasons = { NoSecrets: 1, WifiAuthTimeout: 4, WifiNetworkLost: 5, WifiClientDisconnected: 2, WifiClientFailed: 3 }
    check("a password just typed and not taken is wrong", [1, 4, 2, 3, 5].map(reason => Model.failure(reason, true, true, reasons)),
      ["Wrong password", "Wrong password", "Check the password", "Check the password", "Out of reach"])
    check("one saved that is not there is asked for", Model.failure(1, true, false, reasons), "Password needed")
    check("the join scripts' ends", [3, 10, 11, 12, 13, 14, 1].map(code => Model.scriptFailure(code, reasons)),
      ["Took too long to connect", "Not confirmed", "Wrong password", "Cannot join", "Not let in", "Out of reach", "Could not connect"])
    check("a note where there is more to say", [3, 10, 11, 12, 13, 14, 1].map(code => Model.scriptNote(code, false) !== ""), [false, true, false, true, true, false, false])

    // The server of a school's network.
    check("a domain", ["Radius.Uni.it.", "uni", "10.0.0.1", "-uni.it", "uni..it", "", null].map(Model.domainName), ["radius.uni.it", "", "", "", "", "", ""])
    check("a server's domain from the username", ["ana@Uni.it", " a@b@studenti.unimi.it ", "ana", "UNI\\ana", "ana@10.0.0.1"].map(Model.domainOf), ["uni.it", "studenti.unimi.it", "", "", ""])
    check("none from a mail service's address", ["ana@gmail.com", "ana@hotmail.co.uk", "ana@yahoo.com.br", "ana@gmail.uni.it"].map(Model.domainOf), ["", "", "", "gmail.uni.it"])

    // VPNs.
    check("the VPNs among the profiles, by name", Model.vpns("a:802-11-wireless:yes:Home\nb:wireguard:no:Work: Rome\nc:vpn:yes:Office\n:wireguard:no:x\n"),
      [{ uuid: "c", name: "Office", active: true }, { uuid: "b", name: "Work: Rome", active: false }])
    check("the secret nmcli misses", [Model.missingSecret("Warning: password for 'vpn.secrets.password' not given in 'passwd-file' and nmcli cannot ask without '--ask' option."), Model.missingSecret("Error: no")], ["vpn.secrets.password", ""])
    check("and what it is called", ["vpn.secrets.password", "vpn.secrets.cert-pass", "vpn.secrets.http-proxy-password", ""].map(Model.secretName), ["Password", "Certificate password", "Proxy password", "Password"])
    check("why a VPN does not connect, without nmcli's hint", [Model.trouble("Error: Connection activation failed: The connection attempt timed out\nHint: use 'journalctl -xe NM_CONNECTION=u' to get more details."), Model.trouble("")], ["The connection attempt timed out.", ""])
    check("a secret as nmcli's file has it", Model.secretFile({ "vpn.secrets.password": "aé 9" }), "vpn.secrets.password:a\\303\\251\\0409\n")

    // The rows.
    const networks = [{ key: "Home", group: Model.KNOWN }, { key: "Cafe", group: "" }, Model.HIDDEN]
    const names = entries => entries.map(one => one.key)
    const shown = Model.entries(networks, [{ uuid: "v" }], true)
    check("what is the user's first, the changing part last", names(shown), ["wifi:Home", "vpn:v", "wifi:Cafe", "other"])
    check("a section for each part", Rows.groups(shown).map(group => [group, Rows.keys(shown, group)]),
      [["Known networks", ["wifi:Home"]], ["VPN", ["vpn:v"]], ["Other networks", ["wifi:Cafe", "other"]]])
    check("with Wi-Fi off, the VPNs alone", names(Model.entries([Model.HIDDEN], [{ uuid: "v" }], false)), ["vpn:v"])

    const before = [{ key: "a", group: "K" }, { key: "b", group: "" }]
    const now = [{ key: "c", group: "K", more: 1 }, { key: "b", group: "" }]
    check("a list no one is at is in the best order", Rows.arrange(before, now, false, ["K", ""]), [{ key: "c", group: "K" }, { key: "b", group: "" }])
    check("held, each row stays, and a new one goes last", Rows.arrange(before, now, true, ["K", ""]), [{ key: "a", group: "K" }, { key: "b", group: "" }, { key: "c", group: "" }])
    check("in the section it belongs to, where that is further down", Rows.arrange(before.slice(0, 1), now, true, ["K", ""]), [{ key: "a", group: "K" }, { key: "c", group: "K" }, { key: "b", group: "" }])
    check("held with nothing in it, it fills", Rows.arrange([], now, true, ["K", ""]).length, 2)

    console.log("DONE")
    Qt.quit()
  }
}
