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
    check(same(["ana@Uni.it", " ana@uni.it ", "ana@b@radius.uni.it", "ana@uni.it.", "ana@xn--80ak6aa92e.xn--p1ai", "ana", "UNI\\ana", "ana@", "ana@localhost", "ana@-uni.it", "ana@uni..it", "ana@10.0.0.1", "ana@[::1]", "ana@uni.it..", "", null].map(Model.realm), ["uni.it","uni.it","radius.uni.it","uni.it","xn--80ak6aa92e.xn--p1ai","","","","","","","","","","",""]), "an identity's realm: a domain name after its last @, a dot at its end let go, never an address")
    check(same(Model.joinArgs("eduroam", " ana@Uni.it ", "wlp9s0", "check"), ["join","eduroam","wlp9s0","check","uni.it"]), "the join's arguments: a join first, no identity among them, the server checked against its realm")
    check(same(Model.joinArgs("eduroam", "ana@uni.it", "wlp9s0", "unchecked", "uni.it"), ["join","eduroam","wlp9s0","unchecked"]), "joined without the check, no domain")
    check(same(Model.joinArgs("eduroam", " ana@uni.it ", "wlp9s0", "saved", "uni.it"), ["join","eduroam","wlp9s0","check",""]), "checked as a saved profile of anything else's does: a check with no domain, which the script takes its checks for")
    check(same(["", "saved:uni.it\nsaved:\nunchecked\n", "unchecked", "saved\nsaved:a.it\nother"].map(Model.looked), [{ realms: [], unchecked: false }, { realms: ["uni.it"], unchecked: true }, { realms: [], unchecked: true }, { realms: ["a.it"], unchecked: false }]), "the look's words: the realms whose joins take another's checks, none of no realm, and one checking too little")
    check(same(["Uni.it.", "radius.uni.it", "uni", "10.0.0.1", "uni..it", "-uni.it", "", null].map(Model.domainName), ["uni.it","radius.uni.it","","","","","",""]), "a server's domain: a domain name, in lower case, a dot at its end let go, never an address")
    check(same(["gmail.com", "outlook.it", "hotmail.co.uk", "yahoo.com.br", "libero.it", "uni.it", "outlook.uni.it", "gmail.uni.it", "studenti.unimi.it"].map(Model.mailDomain), [true,true,true,true,true,false,false,false,false]), "a big mail service's domains, in any country, and no school's")
    check(same(["ana@Gmail.com", "ana@uni.it", "ana", ""].map(Model.serverRealm), ["","uni.it","",""]), "a mail address gives no realm to check the server against")
    check(same(["ana@gmail.com", "ana@outlook.it", "ana@uni.it", "ana", ""].map(Model.mailRealm), [true,true,false,false,false]), "the identity a mail address")
    check(same(["bob", "UNI\\bob", "bob@10.0.0.1", "bob@gmail.com", "bob@uni.it", " ", ""].map(Model.asksDomain), [true,true,true,true,false,false,false]), "the domain asked for where an identity is typed with no realm, or a mail service's")
    check(same([["bob", ""], ["bob", " Uni.it "], ["bob", "uni"], ["bob", "10.0.0.1"], [" bob@Lab.uni.it ", ""], [" bob@Lab.uni.it ", "Uni.it"], ["ana@studenti.unimi.it", "unimi.it"], ["ana@studenti.unimi.it", "unimi"], ["ana@gmail.com", ""], ["ana@gmail.com", "uni.it"], ["", "uni.it"]].map(p => Model.serverDomain(p[0], p[1])), ["","uni.it","","","lab.uni.it","uni.it","unimi.it","","","uni.it","uni.it"]), "the server's domain: one typed wins, what is no domain gives none; else the realm, never a mail service's")
    check(same(Model.joinArgs("staff", "bob", "wlan0", "check", " Corp.IT "), ["join","staff","wlan0","check","corp.it"]), "with no realm, the domain typed")
    check(same(Model.joinArgs("staff", "bob@lab.corp.it", "wlan0", "check", ""), ["join","staff","wlan0","check","lab.corp.it"]), "with a realm and none typed, the realm")
    check(same(Model.joinArgs("staff", "bob@lab.corp.it", "wlan0", "check", "corp.it"), ["join","staff","wlan0","check","corp.it"]), "with a realm, a domain typed wins")
    check(same(Model.joinArgs("look", "bob@corp.it", "wlan0", "check", ""), ["join","look","wlan0","check","corp.it"]), "a network called look is joined as any other")
    check(same([" pa ss ", "   ", "a\nb\tc", "é€😀", "\u0000x"].map(Model.passwordHex), ["0x20706120737320", "0x202020", "0x610a620963", "0xc3a9e282acf09f9880", "0x0078"]), "a password as its UTF-8 bytes in hex: spaces, line breaks and all")
    check(same(Model.joinInput(" ana@Uni.it ", " pa ss "), "0x616e6140556e692e6974\n0x20706120737320\n"), "the join's stdin: the identity, without the spaces at its ends, and the password, in hex, a line each")
    const reasons = { NoSecrets: 1, WifiAuthTimeout: 2, WifiNetworkLost: 3, WifiClientDisconnected: 4, WifiClientFailed: 5 }
    check(same([[Model.UNCONFIRMED, 1], [Model.UNCONFIRMED, undefined], [Model.UNCONFIRMED_SAVED, 1], [Model.SHARED, 1], [Model.NEEDS_DOMAIN, 1], [Model.REFUSED, 1], [Model.TIMED_OUT, 1], [1, 1], [1, 3], [1, undefined], [2, 1]].map(([code, reason]) => Model.enterpriseFailure(code, reason, reasons)), [Model.UNCONFIRMED_TEXT, Model.UNCONFIRMED_TEXT, Model.UNCONFIRMED_TEXT, Model.DOMAIN_SHARED, Model.SAVED_GONE, "Wrong password", "Timed out connecting", "Passphrase required", "Network lost", "Failed to connect", "Passphrase required"]), "an enterprise join's failure: its script's word over NetworkManager's reason")
    const own = [Model.UNCONFIRMED, Model.REFUSED, Model.BUSY, Model.UNCONFIRMED_SAVED, Model.SHARED, Model.NEEDS_DOMAIN]
    check(same([Model.TIMED_OUT].concat(own), [3, 10, 11, 12, 13, 14, 15]) && [0, 1, 2, 126, 127, 143].every(code => own.indexOf(code) < 0), "the script's codes: nmcli's own for a timeout, and its own that no plain failure gives")

    check(same([Model.beyond("radio", 1, { rows: true }), Model.beyond("radio", 1, { rows: false }), Model.beyond("rows", -1, { radio: true }), Model.beyond("rows", -1, { radio: false }), Model.beyond("radio", -1, { rows: true }), Model.beyond("rows", 1, { radio: true })], ["rows","radio","radio","rows","radio","rows"]), "the cursor's stops: the switch above the networks")

    console.log("DONE")
    Qt.quit()
  }
}
