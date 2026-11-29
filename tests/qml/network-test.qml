import QtQuick
import Quickshell
import "plugins/panels/network/Model.js" as Model

// The network panel's own rules: the bar's glyph, the header's words, the
// headings over the rows, how an enterprise network's server is checked and
// what its failed join says (network-enterprise-test.qml joins one), and
// the keys' cursor. The rows themselves are
// Commons/Wifi.js's (wifi-test.qml).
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
    check(same([Model.linkGlyph("wifi", 55), Model.linkGlyph("ethernet", 0), Model.linkGlyph("", 0), Model.linkGlyph("wwan", 90)], ["󰤢","󰈀","󰤮","󰤮"]), "the link's glyph")
    check(same([Model.linkName("ethernet", true), Model.linkName("wifi", true), Model.linkName("disconnected", true), Model.linkName("disconnected", false)], ["Ethernet","Wi-Fi","Wi-Fi","Network"]), "the header's title")
    check(same([Model.linkNote("ethernet", false, true, false), Model.linkNote("wifi", false, true, false), Model.linkNote("disconnected", false, true, false), Model.linkNote("wifi", true, true, false), Model.linkNote("wifi", true, true, true), Model.linkNote("disconnected", true, true, false), Model.linkNote("disconnected", false, false, false)], ["Connected","Turned Off","Turned Off","Connected","Sign in required","Not connected","Not connected"]), "the header's note")
    check(same([0, 1, 2, 3, 9].map(i => Model.rowHeading([{ known: true }, { known: true }, { known: false }, { known: false }], i)), ["KNOWN NETWORKS","","OTHER NETWORKS","",""]), "headings over the known and the rest")
    check(same([0, 1].map(i => Model.rowHeading([{ known: false }, { known: false }], i)), ["OTHER NETWORKS",""]), "with none known")
    check(same([Model.canForget({ known: true, connected: false }), Model.canForget({ known: true, connected: true }), Model.canForget({ known: false }), Model.canForget(null)], [true,false,false,false]), "what can be forgotten")
    check(same(["ana@Uni.it", " ana@uni.it ", "ana@b@radius.uni.it", "ana", "UNI\\ana", "ana@", "ana@localhost", "ana@uni.it.", "ana@-uni.it", "ana@uni..it", "", null].map(Model.realm), ["uni.it","uni.it","radius.uni.it","","","","","","","","",""]), "an identity's realm: a domain name after its last @, or none")
    check(same(Model.serverChecks("ana@Uni.it", true), ["802-1x.system-ca-certs","yes","802-1x.domain-suffix-match","uni.it"]), "the server checked: the system's trust and the realm's domain")
    check(same(Model.serverChecks("ana", true), ["802-1x.system-ca-certs","yes"]), "with no realm, the system's trust alone")
    check(same(Model.serverChecks("ana@uni.it", false), []), "joined without the check: none")
    const reasons = { NoSecrets: 1, WifiAuthTimeout: 2, WifiNetworkLost: 3, WifiClientDisconnected: 4, WifiClientFailed: 5 }
    check(same([[Model.UNCONFIRMED, 1], [Model.UNCONFIRMED, undefined], [Model.REFUSED, 1], [1, 1], [1, 3], [1, undefined]].map(([code, reason]) => Model.enterpriseFailure(code, reason, reasons)), [Model.UNCONFIRMED_TEXT, Model.UNCONFIRMED_TEXT, "Wrong password", "Passphrase required", "Network lost", "Failed to connect"]), "an enterprise join's failure: its script's word over NetworkManager's reason")
    check(Model.UNCONFIRMED !== Model.REFUSED && [0, 1, 2, 126, 127].every(code => code !== Model.UNCONFIRMED && code !== Model.REFUSED), "the script's codes are its own, not bash's or a plain failure's")
    check(Model.ENTERPRISE_SCRIPT.indexOf("undefined") < 0 && Model.ENTERPRISE_SCRIPT.indexOf("exit " + Model.UNCONFIRMED + " ") >= 0 && Model.ENTERPRISE_SCRIPT.indexOf("exit " + Model.REFUSED + " ") >= 0, "the script ends in those codes")

    check(same([Model.beyond("radio", 1, { rows: true }), Model.beyond("radio", 1, { rows: false }), Model.beyond("rows", -1, { radio: true }), Model.beyond("rows", -1, { radio: false }), Model.beyond("radio", -1, { rows: true }), Model.beyond("rows", 1, { radio: true })], ["rows","radio","radio","rows","radio","rows"]), "the cursor's stops: the switch above the networks")

    console.log("DONE")
    Qt.quit()
  }
}
