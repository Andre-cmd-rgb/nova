import QtQuick
import Quickshell
import "plugins/panels/network/Model.js" as Model

// The network panel's own rules: the bar's glyph, the header's words, the
// headings over the rows, and the keys' cursor. The rows themselves are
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
    check(same(Model.ENTERPRISE_SCRIPT, "u=$(uuidgen); IFS= read -r pw; nmcli connection add type wifi con-name \"$1\" ssid \"$1\" connection.uuid \"$u\" wifi-sec.key-mgmt wpa-eap 802-1x.eap peap 802-1x.phase2-auth mschapv2 802-1x.identity \"$2\" 802-1x.auth-timeout 8 >/dev/null && printf 'set 802-1x.password %s\\nsave\\nquit\\n' \"$pw\" | nmcli connection edit uuid \"$u\" >/dev/null && nmcli connection up uuid \"$u\" || { nmcli connection delete uuid \"$u\" >/dev/null 2>&1; false; }"), "the enterprise script")

    check(same([Model.beyond("radio", 1, { rows: true }), Model.beyond("radio", 1, { rows: false }), Model.beyond("rows", -1, { radio: true }), Model.beyond("rows", -1, { radio: false }), Model.beyond("radio", -1, { rows: true }), Model.beyond("rows", 1, { radio: true })], ["rows","radio","radio","rows","radio","rows"]), "the cursor's stops: the switch above the networks")

    console.log("DONE")
    Qt.quit()
  }
}
