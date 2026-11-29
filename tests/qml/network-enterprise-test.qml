// stub: bin/nmcli nmcli
// stub: bin/journalctl journalctl
// stub: bin/uuidgen uuidgen
// platform: wayland
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Networking
import "plugins/panels/network"
import "plugins/panels/network/Model.js" as Model

// The network panel joining a WPA Enterprise network: the real Panel.qml on
// a fake bar, given a stand-in for NetworkManager's radio and its networks
// (the panel's <networking>), running its real bin/join-enterprise with
// nmcli and journalctl as stubs, so that no NetworkManager and no journal
// of the machine's is reached. The stub nmcli reads its edit prompt as the
// real one does. What is checked: the server is checked unless the user
// chose otherwise; the password reaches nmcli exactly, and on no command
// line; a server not confirmed is told apart from a wrong password, by
// wpa_supplicant's lines of this card alone; only the first offers to join
// without the check, which no key takes, says what it saves, and has Edit
// beside it; a join's end is told to it alone; joined, the earlier
// enterprise profile for the network goes, never a VPN's; a closed panel
// opens no prompt, and a click on the row, opened again, shows the fields
// at once; a known network's prompt, opened when its saved secrets failed,
// is never answered by joining the saved profile again.
// tests/unit/shell/join-enterprise.bats takes the script through the rest.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property string uuid: "0b6d2a54-5c1e-4d7e-9a3f-2f1c8e4b7a10"
  readonly property string secret: "  pass word; $(touch pwned) "
  readonly property string cursorRead: "journalctl -q -n 1 --show-cursor -o cat"
  readonly property string listed: "nmcli -t -f UUID,TYPE connection show"
  readonly property string up: "nmcli --wait 25 connection up uuid U ifname wlp9s0"
  readonly property string earlier: "1111aaaa-0000-4000-8000-000000000001"
  readonly property string linesRead: "journalctl -q -o cat --after-cursor s=stub;i=1 _SYSTEMD_UNIT=wpa_supplicant.service _UID=0"
  readonly property string certError: "wlp9s0: CTRL-EVENT-EAP-STARTED EAP authentication started\n" +
    "wlp9s0: CTRL-EVENT-EAP-TLS-CERT-ERROR reason=1 depth=1 subject='/CN=Uni CA' err='self-signed certificate in certificate chain'\n" +
    "wlp9s0: CTRL-EVENT-EAP-FAILURE EAP authentication failed"
  readonly property string refused: "wlp9s0: CTRL-EVENT-EAP-STARTED EAP authentication started\n" +
    "wlp9s0: EAP-MSCHAPV2: failure message: 'E=691 R=0 V=3' (retry not allowed, error 691)\n" +
    "wlp9s0: CTRL-EVENT-EAP-FAILURE EAP authentication failed"
  readonly property string otherCard: "wlp2s0: CTRL-EVENT-EAP-TLS-CERT-ERROR reason=1 depth=0 subject='/CN=x' err='unable to get local issuer certificate'"

  property QtObject fakeBar: QtObject {
    readonly property int thickness: 30
    readonly property string fontFamily: "monospace"
    readonly property color foreground: "white"
    readonly property color background: "black"
    readonly property color textColour: "white"
    readonly property color urgent: "red"
    readonly property bool textFades: false
    readonly property bool peek: false
    property var popup: null
    property var buttons: []
    property QtObject tip: QtObject {
      function ask(button, text) {}
      function withdraw(button) {}
    }
    property QtObject shell: QtObject {
      function serviceFor(id) { return null }
    }
    function listButton(button, on) {}
    function claimPopup(key, open) { popup = open ? key : null }
    function inWindow(item, window) { return false }
    function nextPanel(owner, step) { return false }
    function run(command) {}
  }

  // A network as Quickshell.Networking gives one; NetworkManager would join
  // it, the test says when it has.
  component FakeNetwork: QtObject {
    property string name: ""
    property bool connected: false
    property bool known: false
    property bool stateChanging: false
    property real signalStrength: 0.5
    property int security: WifiSecurityType.Wpa2Eap
    property int connects: 0
    signal connectionFailed(int reason)
    function connect() { connects++ }
    function connectWithPsk(psk) {}
    function disconnect() {}
    function forget() {}
  }

  FakeNetwork { id: eduroam; name: "eduroam"; signalStrength: 0.8 }
  FakeNetwork { id: staff; name: "staff"; signalStrength: 0.6; security: WifiSecurityType.Wpa3SuiteB192 }

  QtObject {
    id: radio
    property string name: "wlp9s0"
    property int type: DeviceType.Wifi
    property bool connected: false
    property bool scannerEnabled: false
    property var networks: ({ values: [eduroam, staff] })
  }

  QtObject {
    id: networking
    property int backend: NetworkBackendType.NetworkManager
    property var devices: ({ values: [radio] })
    property int connectivity: NetworkConnectivity.Unknown
    property bool wifiEnabled: true
  }

  property Panel panel: Panel { bar: test.fakeBar; networking: networking }

  FileView { id: calls; path: test.home + "/stub-calls"; printErrors: false; blockAllReads: true }
  FileView { id: sets; path: test.home + "/nmcli-set"; printErrors: false; blockAllReads: true }
  FileView { id: upExit; path: test.home + "/nmcli-up-exit"; printErrors: false; blockWrites: true }
  FileView { id: upSleep; path: test.home + "/nmcli-up-sleep"; printErrors: false; blockWrites: true }
  FileView { id: profiles; path: test.home + "/nmcli-profiles"; printErrors: false; blockWrites: true }
  FileView { id: journal; path: test.home + "/journal"; printErrors: false; blockWrites: true }

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    check(ok, what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  // Waits for <done> to hold, then calls <then>; fails <what> after 5 s.
  function when(done, then, what) {
    waiter.done = done
    waiter.then = then
    waiter.what = what
    waiter.left = 100
    waiter.start()
  }

  Timer {
    id: waiter
    property var done: null
    property var then: null
    property string what: ""
    property int left: 0
    interval: 50
    repeat: true
    onTriggered: {
      if (done()) {
        stop()
        then()
      } else if (--left <= 0) {
        stop()
        test.check(false, what)
        test.finish()
      }
    }
  }

  // Calls <then> once <ms> have gone by.
  function after(ms, then) {
    later.then = then
    later.interval = ms
    later.start()
  }

  Timer {
    id: later
    property var then: null
    onTriggered: then()
  }

  // The panel's PanelSurface, which its widget keeps among its data.
  function surface() {
    for (const child of panel.data) if (child.keys !== undefined && child.host !== undefined) return child
    return null
  }

  // The first Item under <item>, the surface's content included, for which
  // <test> holds, or null.
  function find(item, test) {
    const below = item.contentItem ? [item.contentItem] : item.children
    for (const child of below) {
      if (test(child)) return child
      const deeper = find(child, test)
      if (deeper) return deeper
    }
    return null
  }

  function shown(test) {
    return find(surface(), item => item.visible && test(item))
  }

  function field(placeholder) {
    return shown(item => item.placeholderText === placeholder)
  }

  // A button by its words, shown.
  function button(words) {
    return shown(item => item.text === words && typeof item.clicked === "function")
  }

  function offer() {
    return button("Join Without Checking")
  }

  function said(words) {
    return shown(item => item.text === words) !== null
  }

  // The calls the stubs noted, a line each, the uuid as U: all of them, or
  // those since the last start().
  function all() {
    calls.reload()
    return calls.text().split("\n").filter(line => line !== "").map(line => line.split(test.uuid).join("U"))
  }

  property int mark: 0

  function noted() {
    return all().slice(mark)
  }

  // What nmcli's edit prompt set, since the last start(): the stub notes
  // each set as <property>=<value>, as the real prompt would take it.
  property int setMark: 0

  function setsNoted() {
    sets.reload()
    return sets.text().split("\n").filter(line => line !== "").slice(setMark)
  }

  // Bytes in hex ("0x...") as the UTF-8 text they are.
  function fromHex(hex) {
    return decodeURIComponent(hex.slice(2).replace(/../g, "%$&"))
  }

  // A join to come: how nmcli's `connection up` ends, and what the journal
  // has of it. Never an empty text: a FileView that has not read its file
  // takes "" for what it holds already, and writes nothing.
  function start(code, lines) {
    mark = all().length
    sets.reload()
    setMark = sets.text().split("\n").filter(line => line !== "").length
    upExit.setText(code + "\n")
    journal.setText(lines + "\n")
  }

  // The script's calls for a join that fails: the profile made, the
  // password set, the cursor taken, the attempt, wpa_supplicant's lines
  // read, and the profile taken away.
  function failedJoin(ssid, identity, checks) {
    return [test.listed,
      "nmcli connection add type wifi con-name " + ssid + " ssid " + ssid + " connection.uuid U connection.autoconnect no wifi-sec.key-mgmt wpa-eap 802-1x.eap peap 802-1x.phase2-auth mschapv2 802-1x.identity " + identity + " 802-1x.auth-timeout 8" + (checks ? " " + checks : ""),
      "nmcli connection edit uuid U",
      test.cursorRead,
      "nmcli --wait 25 connection up uuid U ifname wlp9s0",
      test.linesRead,
      "nmcli connection delete uuid U"]
  }

  function rowOf(ssid) {
    return panel.rows.find(row => row.ssid === ssid)
  }

  // The call that made the join's profile, since the last start().
  function addLine() {
    return noted().find(line => line.startsWith("nmcli connection add")) || ""
  }

  // Types into the open prompt, and presses Enter.
  function type(identity, password) {
    field("Identity (user@domain)").text = identity
    const box = field("Passphrase")
    box.text = password
    box.accepted()
  }

  Component.onCompleted: Qt.callLater(begin)

  function begin() {
    profiles.setText("\n")
    panel.open()
    when(() => !!rowOf("eduroam") && !!rowOf("staff"), ask, "the panel lists the two enterprise networks")
  }

  function ask() {
    panel.joinOrLeave(rowOf("eduroam"))
    check(field("Identity (user@domain)") !== null && field("Passphrase") !== null, "a click on an enterprise network asks for an identity and a password")
    start(4, test.certError)
    type(" ana@Uni.it ", test.secret)
    same([panel.busy, !!panel.doing && panel.doing.scripted], [true, true], "Enter joins, through the script")
    // NetworkManager's word comes before the script ends, and waits for it.
    eduroam.connectionFailed(ConnectionFailReason.NoSecrets)
    same(panel.busy, true, "NetworkManager's reason alone does not end an enterprise join")
    panel.enterpriseEnded(panel.doing.run - 1, Model.UNCONFIRMED)
    same(panel.busy, true, "nor does the end of a join begun before it")
    when(() => !panel.busy, unconfirmed, "the join that fails the server's check ends")
  }

  function unconfirmed() {
    same(noted(), failedJoin("eduroam", "ana@Uni.it", "802-1x.system-ca-certs yes 802-1x.domain-suffix-match uni.it"), "the profile checks the server against the realm's domain; the identity goes without the spaces at its ends; this attempt's lines, of wpa_supplicant's own unit as root, are read")
    const given = setsNoted()
    same(given, ["802-1x.password-raw=" + Model.passwordHex(test.secret), "save"], "the password goes to nmcli's prompt as its bytes")
    check(given.length > 0 && fromHex(given[0].split("=")[1]) === test.secret, "and nmcli takes it exactly, the spaces at its ends and all")
    check(calls.text().indexOf("pass word") < 0 && calls.text().indexOf(Model.passwordHex(test.secret)) < 0, "and from no command line")
    same(panel.failure, { ssid: "eduroam", why: Model.UNCONFIRMED_TEXT, unconfirmed: true }, "a certificate wpa_supplicant refused on this card: the server could not be confirmed")
    check(said(Model.UNCONFIRMED_TEXT), "the prompt says so")
    check(said(Model.UNCHECKED_NOTE), "and says that joining without the check saves it unchecked")
    check(offer() !== null && button("Edit") !== null, "offering to join without the check, or to edit")
    check(field("Passphrase") === null, "in place of the fields")
    after(100, unfocused)
  }

  function unfocused() {
    const keys = surface().keys
    mark = all().length
    check(!offer().activeFocus && !keys.typing, "the offer has no focus: the panel's keys have the keys")
    keys.activated(Qt.Key_Return)
    same([noted().length, panel.busy, offer() !== null], [0, false, true], "a stray Return takes nothing")
    keys.stepped(0, 0)
    keys.activated(Qt.Key_Return)
    same([noted().length, panel.busy], [0, false], "nor a Return on the row, which joins nothing")
    check(field("Passphrase") !== null && offer() === null, "and brings the fields back, as Edit does")
    same([field("Identity (user@domain)").text, field("Passphrase").text], [" ana@Uni.it ", test.secret], "with what was typed")
    start(4, test.certError)
    field("Passphrase").accepted()
    when(() => !panel.busy, again, "the second checked join ends")
  }

  function again() {
    check(offer() !== null, "the same server again: the offer again")
    button("Edit").clicked()
    check(field("Passphrase") !== null && offer() === null && field("Passphrase").text === test.secret, "Edit: the fields again, with what was typed")
    start(4, test.certError)
    field("Passphrase").accepted()
    when(() => !panel.busy, () => after(2300, stays), "the third checked join ends")
  }

  function stays() {
    check(offer() !== null && said(Model.UNCONFIRMED_TEXT), "the offer stays past the two seconds a failure shows for")
    start(4, test.refused)
    offer().clicked()
    same(panel.busy, true, "taken, it joins once more")
    when(() => !panel.busy, uncheckedRefused, "the join without the check ends")
  }

  function uncheckedRefused() {
    same(addLine(), failedJoin("eduroam", "ana@Uni.it", "")[1], "without the check: no trust, no domain")
    same(panel.failure, { ssid: "eduroam", why: "Wrong password", unconfirmed: false }, "a password the server refused is a wrong password")
    check(offer() === null, "with no offer")
    when(() => field("Passphrase") !== null, retry, "after two seconds, the password is asked again")
  }

  // NetworkManager has an earlier enterprise profile for the network, one
  // for another, and a VPN.
  function retry() {
    profiles.setText(test.earlier + "\t802-11-wireless\teduroam\twpa-eap\n" +
      "2222bbbb-0000-4000-8000-000000000002\t802-11-wireless\teduroam-guest\twpa-eap\n" +
      "3333cccc-0000-4000-8000-000000000003\tvpn\t\t\n")
    start(0, "")
    field("Passphrase").accepted()
    when(() => noted().indexOf(test.up) >= 0, () => {
      same(addLine(), failedJoin("eduroam", "ana@Uni.it", "")[1], "a try after that from the same prompt leaves the server unchecked too")
      eduroam.known = true
      eduroam.connected = true
      when(() => !panel.busy && noted().some(line => line.startsWith("nmcli connection delete")), joined, "the network NetworkManager joined settles the join")
    }, "the script runs")
  }

  function joined() {
    const lines = noted()
    same(lines.slice(0, 4), [test.listed, "nmcli -e no -g 802-11-wireless.ssid connection show uuid " + test.earlier,
      "nmcli -e no -g 802-11-wireless-security.key-mgmt connection show uuid " + test.earlier,
      "nmcli -e no -g 802-11-wireless.ssid connection show uuid 2222bbbb-0000-4000-8000-000000000002"], "the Wi-Fi profiles asked for their SSID, never the VPN")
    same(lines.slice(lines.indexOf(test.up)), [test.up, "nmcli connection modify uuid U connection.autoconnect yes", "nmcli connection delete uuid " + test.earlier], "joined: autoconnect on, and the earlier enterprise profile for the network deleted, no other")
    same([panel.failure, field("Passphrase"), offer()], [null, null, null], "and no failure, and the prompt put away")
    eduroam.known = false
    eduroam.connected = false
    profiles.setText("\n")

    // WPA3 Enterprise asks for an identity too. Its identity has no realm,
    // and the only certificate error is another card's.
    panel.joinOrLeave(rowOf("staff"))
    check(field("Identity (user@domain)") !== null, "WPA3 Enterprise asks for an identity")
    start(4, test.otherCard)
    type("bob", "wrong")
    staff.connectionFailed(ConnectionFailReason.NoSecrets)
    when(() => !panel.busy, anotherCard, "the join of a second network ends")
  }

  function anotherCard() {
    same(addLine(), failedJoin("staff", "bob", "802-1x.system-ca-certs yes")[1], "with no realm: the system's trust alone")
    same(panel.failure, { ssid: "staff", why: "Passphrase required", unconfirmed: false }, "another card's certificate error: NetworkManager's reason, and no offer")
    check(offer() === null, "no offer")
    when(() => field("Passphrase") !== null, () => after(50, both), "the password asked again")
  }

  function both() {
    check(field("Passphrase").activeFocus && !field("Identity (user@domain)").activeFocus, "asked again with the identity typed: the password has the keys")
    start(4, test.certError + "\n" + test.refused)
    field("Passphrase").accepted()
    when(() => !panel.busy, () => {
      same(panel.failure, { ssid: "staff", why: "Wrong password", unconfirmed: false }, "both lines in one attempt: the password went to a server that passed the check, and was refused")
      check(offer() === null, "never an offer then")
      reopened()
    }, "the join with both lines ends")
  }

  // Closed while the failure shows (Escape does so too), and opened again:
  // a click on the row shows the fields at once, the failure gone.
  function reopened() {
    panel.close()
    panel.open()
    after(100, () => {
      check(said("Wrong password"), "opened again: the row says how the join failed")
      panel.joinOrLeave(rowOf("staff"))
      check(field("Passphrase") !== null && panel.failure === null, "a click on it: the fields at once, with no failure left in their place")
      after(50, () => {
        check(field("Identity (user@domain)").activeFocus, "the identity, empty, has the keys")
        closing()
      })
    })
  }

  // Closed while the join runs: NetworkManager's word opens no prompt, and
  // the row says how it ended once the panel opens again.
  function closing() {
    upSleep.setText("1\n")
    start(4, test.certError)
    type("bob", "wrong")
    panel.close()
    staff.connectionFailed(ConnectionFailReason.NoSecrets)
    same(panel.opened, false, "the panel closes while the join runs")
    when(() => !panel.busy, () => {
      upSleep.setText("0\n")
      panel.open()
      after(100, () => {
        same(field("Passphrase"), null, "opened again: no prompt reopened behind it")
        same(panel.failure, { ssid: "staff", why: Model.UNCONFIRMED_TEXT, unconfirmed: true }, "the row says the server could not be confirmed")
        check(said(Model.UNCONFIRMED_TEXT), "on the row")
        panel.joinOrLeave(rowOf("staff"))
        check(field("Passphrase") !== null && offer() === null && panel.failure === null, "a fresh prompt: the fields, empty, and no offer, as nothing typed is left to join with")
        panel.close()
        known()
      })
    }, "the join of the closed panel ends")
  }

  // A known enterprise network whose saved secrets fail: the prompt opens
  // under it, and once it shows the offer, a click or Return on the row
  // brings back the fields, never a join of the saved profile.
  function known() {
    eduroam.known = true
    panel.open()
    panel.syncRows()
    panel.joinOrLeave(rowOf("eduroam"))
    same([eduroam.connects, panel.busy, !!panel.doing && panel.doing.scripted], [1, true, false], "a known network: its saved profile joined")
    eduroam.connectionFailed(ConnectionFailReason.NoSecrets)
    same([panel.busy, panel.failure && panel.failure.why], [false, "Passphrase required"], "its secrets failed: said")
    when(() => field("Identity (user@domain)") !== null, () => {
      start(4, test.certError)
      type("ana@uni.it", "secret")
      when(() => !panel.busy, knownOffer, "the known network's join ends")
    }, "the prompt asks for an identity and a password")
  }

  function knownOffer() {
    check(offer() !== null, "the server not confirmed: the offer")
    mark = all().length
    panel.joinOrLeave(rowOf("eduroam"))
    check(field("Passphrase") !== null && offer() === null && field("Passphrase").text === "secret", "a click on the row: the fields again, with what was typed")
    same([eduroam.connects, panel.busy, noted().length], [1, false, 0], "and no join of the saved profile")
    start(4, test.certError)
    field("Passphrase").accepted()
    when(() => !panel.busy, () => {
      const keys = surface().keys
      keys.stepped(0, 0)
      keys.activated(Qt.Key_Return)
      check(field("Passphrase") !== null && offer() === null, "Return on the row: the fields again")
      same([eduroam.connects, panel.busy], [1, false], "and no join of the saved profile either")
      panel.close()
      finish()
    }, "the known network's second join ends")
  }
}
