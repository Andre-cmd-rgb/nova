// stub: bin/nmcli nmcli
// stub: bin/journalctl journalctl
// stub: bin/uuidgen uuidgen
// platform: wayland
import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import Quickshell.Networking
import qs.Commons
import "plugins/panels/network"
import "plugins/panels/network/Model.js" as Model
import "Commons/Wifi.js" as Wifi

// The network panel joining a WPA Enterprise network: the real Panel.qml on
// a fake bar, given a stand-in for NetworkManager's radio and its networks
// (the panel's <networking>), running its real bin/join-enterprise with
// nmcli and journalctl as stubs, so that no NetworkManager and no journal
// of the machine's is reached. The stub nmcli keeps NetworkManager's
// profiles in a file, and reads its edit prompt as the real one does. What
// is checked: the server is checked unless the user chose otherwise, and
// that choice holds for what was typed then alone, saying so; the password
// reaches nmcli exactly, and on no command line; a server not confirmed is
// told apart from a wrong password, by wpa_supplicant's lines of this card
// and this network alone; only the first offers to join without the check,
// which no key takes, says what it saves, and has Edit beside it; while a
// join runs, and while its failure shows, keys reach none of the panel's
// own (w turning Wi-Fi off, Return on the switch, Tab), for a passphrase's
// prompt too; a join's end is told to it alone; an enterprise join is given
// longer than nmcli's own wait, a passphrase's as long as any other action;
// joined, Nova's earlier profile for the network goes, never an installer's
// or a VPN's; an identity with no realm, or a mail service's, is asked for
// the server's domain; once the server could not be confirmed, the domain
// shows, the realm in it, and one typed wins over the realm; a domain too
// broad to check against is asked for again, saying so; a profile of
// anything else's for the network that checks its server, for the realm
// typed, has its checks taken into Nova's own, never changed itself, with
// no domain asked and no offer, and the prompt says so, and how to go on
// once they failed, and that one of anything else's checking too little
// stays; for another realm, Nova's own check; such a profile gone by the
// time of the join, the domain is asked for, saying so; Escape stops a join
// under way, its profile taken away; each network has a listener of its
// own, kept while others come and go; a click on a row does nothing while a
// join runs; a network missing from a scan mid-join leaves the join to its script, a
// script that joined ends the action at once, and a network NetworkManager
// joins after the script timed out takes its failure and its prompt away;
// a closed panel opens no prompt, and a click on the row,
// opened again, shows the fields at once; a known network's prompt, opened
// when its saved secrets failed, is never answered by joining the saved
// profile again. Keys are key presses (QtTest's) to the panel's window, as
// the platform gives them, and a prompt is opened by a click on its row, as
// a user opens one. Each step waits for what it acts on: the box that is to
// have the keys has them (the prompt hands them on a turn later), and a
// frame has been drawn after, so a click lands where its item shows; "the
// offer stays" is the failure's two seconds not running for it. The look
// the panel has at a network's profiles as its prompt opens
// (bin/join-enterprise look) is noted apart from the joins.
// tests/unit/shell/join-enterprise.bats takes the script through the rest.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property string uuid: "0b6d2a54-5c1e-8d7e-9a3f-6e6f76617a10"
  readonly property string secret: "  pass word; $(touch pwned) "
  readonly property string cursorRead: "journalctl -q -n 1 --show-cursor -o cat"
  readonly property string listed: "nmcli -t -f UUID,TYPE connection show"
  readonly property string nameRead: "nmcli -e no -g connection.id connection show uuid "
  readonly property string ssidRead: "nmcli -e no -g 802-11-wireless.ssid connection show uuid "
  readonly property string up: "nmcli --wait 90 connection up uuid U ifname wlp9s0"
  readonly property string shape: "nmcli -e no -t -f 802-11-wireless-security.key-mgmt,802-1x.eap,802-1x.phase2-auth,802-1x.auth-timeout,802-1x.system-ca-certs,802-1x.domain-suffix-match,802-1x.identity,802-1x.anonymous-identity,connection.timestamp,802-1x.phase1-auth-flags,802-1x.ca-cert,802-1x.ca-path,802-1x.domain-match,802-1x.altsubject-matches,802-1x.subject-match,802-1x.phase2-ca-cert,802-1x.phase2-ca-path,802-1x.phase2-domain-suffix-match,802-1x.phase2-domain-match,802-1x.phase2-subject-match,802-1x.phase2-altsubject-matches,802-1x.phase2-autheap connection show uuid "
  readonly property string sieved: "nmcli -e no -t -f connection.uuid,connection.id,802-11-wireless.ssid connection show"
  readonly property string earlier: "1111aaaa-0000-4000-8000-000000000001"
  readonly property string guest: "2222bbbb-0000-4000-8000-000000000002"
  readonly property string installer: "4444dddd-0000-4000-8000-000000000004"
  readonly property string other: "5555eeee-0000-4000-8000-000000000005"
  readonly property string linesRead: "journalctl -q -o cat --after-cursor s=stub;i=1 _SYSTEMD_UNIT=wpa_supplicant.service _UID=0"

  // wpa_supplicant's lines: trying a network on a card, and then its
  // server's certificate refused, or the password refused.
  function trying(ssid, card) {
    return (card || "wlp9s0") + ": SME: Trying to authenticate with 00:11:22:33:44:55 (SSID='" + ssid + "' freq=5180 MHz)"
  }

  function certError(ssid, card) {
    const on = card || "wlp9s0"
    return [trying(ssid, on), on + ": CTRL-EVENT-EAP-STARTED EAP authentication started",
      on + ": CTRL-EVENT-EAP-TLS-CERT-ERROR reason=1 depth=1 subject='/CN=Uni CA' err='self-signed certificate in certificate chain'",
      on + ": CTRL-EVENT-EAP-FAILURE EAP authentication failed"].join("\n")
  }

  function refused(ssid) {
    return [trying(ssid), "wlp9s0: CTRL-EVENT-EAP-STARTED EAP authentication started",
      "wlp9s0: EAP-MSCHAPV2: failure message: 'E=691 R=0 V=3' (retry not allowed, error 691)",
      "wlp9s0: CTRL-EVENT-EAP-FAILURE EAP authentication failed"].join("\n")
  }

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
    // How often a panel handed over to the one beside it (Tab).
    property int switches: 0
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
    function nextPanel(owner, step) {
      switches++
      return false
    }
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
    property int psks: 0
    signal connectionFailed(int reason)
    function connect() { connects++ }
    function connectWithPsk(psk) { psks++ }
    function disconnect() {}
    function forget() {}
  }

  FakeNetwork { id: eduroam; name: "eduroam"; signalStrength: 0.8 }
  FakeNetwork { id: staff; name: "staff"; signalStrength: 0.6; security: WifiSecurityType.Wpa3SuiteB192 }
  FakeNetwork { id: house; name: "home"; signalStrength: 0.4; security: WifiSecurityType.Wpa2Psk }
  FakeNetwork { id: lab; name: "lab"; signalStrength: 0.3; security: WifiSecurityType.Wpa2Psk }

  QtObject {
    id: radio
    property string name: "wlp9s0"
    property int type: DeviceType.Wifi
    property bool connected: false
    property bool scannerEnabled: false
    // A list model, as Quickshell's: a network coming or going is a row
    // more or less, the rest as they were.
    property ScriptModel networks: ScriptModel { values: [eduroam, staff, house] }
  }

  QtObject {
    id: networking
    property int backend: NetworkBackendType.NetworkManager
    property var devices: ({ values: [radio] })
    property int connectivity: NetworkConnectivity.Unknown
    property bool wifiEnabled: true
  }

  property Panel panel: Panel { bar: test.fakeBar; networking: networking }

  // Key presses, as the platform hands them to a window, to the panel's
  // (the window this TestCase is in: a headless compositor has no keyboard
  // to give a layer surface the focus); its helpers only, run by no test
  // runner.
  TestCase {
    id: input
    name: "input"
    when: false
  }

  FileView { id: calls; path: test.home + "/stub-calls"; printErrors: false; blockAllReads: true }
  FileView { id: sets; path: test.home + "/nmcli-set"; printErrors: false; blockAllReads: true }
  FileView { id: upExit; path: test.home + "/nmcli-up-exit"; printErrors: false; blockWrites: true }
  FileView { id: upSleep; path: test.home + "/nmcli-up-sleep"; printErrors: false; blockWrites: true }
  FileView { id: profiles; path: test.home + "/nmcli-profiles"; printErrors: false; blockWrites: true; blockAllReads: true }
  FileView { id: journal; path: test.home + "/journal"; printErrors: false; blockWrites: true }
  FileView { id: device; path: test.home + "/nmcli-device"; printErrors: false; blockWrites: true }
  FileView { id: looksApart; path: test.home + "/nmcli-looks-apart"; printErrors: false; blockWrites: true }
  FileView { id: looks; path: test.home + "/stub-looks"; printErrors: false; blockAllReads: true }
  FileView { id: caFile; path: test.home + "/ca.pem"; printErrors: false; blockWrites: true }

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

  // <then> once <ready> holds and a frame has been drawn after it, which
  // lays out what changed; fails <what> after 5 s.
  function shows(ready, then, what) {
    grabbing = false
    grabbed = false
    when(() => ready() && drawn(), then, what)
  }

  property bool grabbing: false
  property bool grabbed: false
  function drawn() {
    if (!grabbing) grabbing = card().grabToImage(() => { test.grabbed = true })
    return grabbed
  }

  // The panel's card, all it shows (Ui/PopupFace.qml).
  function card() {
    return find(surface(), item => item.contentShown !== undefined && item.contentFades !== undefined)
  }

  // Whether <box> is shown and has the keys.
  function keys(box) {
    return box !== null && box.activeFocus
  }

  function identityAsked() { return keys(field("Identity (user@domain)")) }

  // The fields back, one of them with the keys, as focusFields gives them a
  // turn after they show.
  function fieldsAsked() {
    return field("Passphrase") !== null
      && [field("Identity (user@domain)"), field(Model.DOMAIN_PLACEHOLDER), field("Passphrase")].some(keys)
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

  // Whether a line shown has <words> among its own.
  function mentions(words) {
    return shown(item => typeof item.text === "string" && item.text.indexOf(words) >= 0) !== null
  }

  // The box in place of the fields that says <words> (a join running, or
  // how it failed).
  function news(words) {
    const line = shown(item => item.text === words)
    return line ? line.parent : null
  }

  // The prompt's tick, which joins.
  function tick() {
    return shown(item => item.iconText === "\u{f012c}" && typeof item.clicked === "function")
  }

  // The header's Wi-Fi switch.
  function wifiSwitch() {
    return shown(item => typeof item.toggled === "function" && typeof item.hovered === "function" && item.hasCursor !== undefined)
  }

  // How long the panel gives the action under way before its row says it
  // timed out: its one timer running with an interval of the two.
  function patience() {
    const timer = panel.data.find(child => child.running === true && (child.interval === Model.ENTERPRISE_PATIENCE || child.interval === Wifi.PATIENCE))
    return timer ? timer.interval : 0
  }

  // Presses each key, and lets it go, as a hand on the keyboard would: to
  // the item with the focus in the panel's window, and on up from there
  // for as long as none takes it. A key with modifiers is [key, modifiers].
  function press(...keys) {
    const window = surface().contentItem
    if (input.parent !== window) input.parent = window
    for (const key of keys) {
      if (Array.isArray(key)) input.keyClick(key[0], key[1])
      else input.keyClick(key)
    }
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

  // The calls of the panel's looks at a network's profiles, all of them.
  function looked() {
    looks.reload()
    return looks.text().split("\n").filter(line => line !== "")
  }

  // The call that reads the names and SSIDs of the Wi-Fi profiles <uuids>
  // in one go, and the three that read one profile exactly.
  function sieve(uuids) {
    return test.sieved + uuids.map(uuid => " uuid " + uuid).join("")
  }

  function reads(uuid) {
    return [test.shape + uuid, test.nameRead + uuid, test.ssidRead + uuid]
  }

  // What nmcli's edit prompt set, since the last start(): the stub notes
  // each set as <property>=<value>, as the real prompt would take it.
  property int setMark: 0

  function setsNoted() {
    sets.reload()
    return sets.text().split("\n").filter(line => line !== "").slice(setMark)
  }

  // NetworkManager's profiles now, as the stub keeps them: a line each, its
  // columns split by tabs (uuid, type, name, SSID, key management, EAP and
  // inner methods, sign-in timeout, CA certificate, system CAs, domain,
  // autoconnect), the join's uuid as U.
  function profilesNow() {
    profiles.reload()
    return profiles.text().split("\n").filter(line => line !== "").map(line => line.split(test.uuid).join("U").split("\t"))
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

  // The call that makes the join's profile, named as still joining, with
  // autoconnect off, and an outer identity, anonymous@ the realm, where the
  // identity has one, else a stand-in identity: the real one is set at
  // nmcli's prompt.
  function made(ssid, identity, checks) {
    const realm = Model.realm(identity)
    return "nmcli connection add type wifi con-name " + ssid + " (joining) ssid " + ssid + " connection.uuid U connection.autoconnect no wifi-sec.key-mgmt wpa-eap 802-1x.eap peap 802-1x.phase2-auth mschapv2" + (realm ? " 802-1x.anonymous-identity anonymous@" + realm : " 802-1x.identity anonymous") + " 802-1x.auth-timeout 8" + (checks ? " " + checks : "")
  }

  // The script's calls for a join that fails, with no other profile: the
  // profiles listed, the profile made, the password set, the cursor taken,
  // the attempt, wpa_supplicant's lines read (once more, a moment later,
  // when they tell nothing of this attempt), the profile taken away, and
  // the profiles listed again, for leftovers.
  function failedJoin(ssid, identity, checks, times) {
    const lines = [test.listed, made(ssid, identity, checks), "nmcli connection edit uuid U", test.cursorRead, test.up]
    for (let read = 0; read < (times || 1); read++) lines.push(test.linesRead)
    lines.push("nmcli connection delete uuid U", test.listed)
    return lines
  }

  function rowOf(ssid) {
    return panel.rows.find(row => row.ssid === ssid)
  }

  // The call that made the join's profile, since the last start().
  function addLine() {
    return noted().find(line => line.startsWith("nmcli connection add")) || ""
  }

  // Lays out what waits to be, from <item> up: Qt Quick lays out a list or
  // a column once a frame, as it polishes it, and a click mapped before
  // then lands where an item was, not where it is drawn, which a user
  // clicks on.
  function laidOut(item) {
    for (let up = item; up; up = up.parent) if (typeof up.forceLayout === "function") up.forceLayout()
  }

  // A click on <item>, in the panel's window, where it is drawn.
  function click(item) {
    const window = surface().contentItem
    if (input.parent !== window) input.parent = window
    laidOut(item)
    input.mouseClick(item)
  }

  // The row of network <ssid> as the list shows it, or null.
  function rowItem(ssid) {
    return shown(item => item.ssid === ssid && item.row !== undefined && item.index !== undefined)
  }

  // A click on the row of network <ssid>, as a user's: near its top, on its
  // name, never on its prompt or its forget button.
  function clickRow(ssid) {
    const row = rowItem(ssid)
    if (!row) return check(false, "the row of " + ssid + " is shown, to click")
    const window = surface().contentItem
    if (input.parent !== window) input.parent = window
    laidOut(row)
    input.mouseClick(row, row.width / 3, 10)
  }

  // Whether a field of the prompt has the keys: the prompt shows.
  function prompted() {
    return shown(item => item.placeholderText !== undefined && item.activeFocus) !== null
  }

  // A click on the row of <ssid> once the list shows it, then <then> once
  // its prompt shows, a field with the keys and drawn, or its join is under
  // way, as a user types once the prompt shows.
  function openRow(ssid, then) {
    when(() => rowItem(ssid) !== null, () => {
      clickRow(ssid)
      shows(() => panel.busy || prompted(), then, "the click on " + ssid + " opened its prompt, or joined it")
    }, "the list shows " + ssid)
  }

  // All of <box> typed anew, as a user does: a click in it first, unless it
  // has the keys already (Enter, Tab or a fresh prompt gave them).
  function retype(box, text) {
    if (!box.activeFocus) click(box)
    press([Qt.Key_A, Qt.ControlModifier])
    if (text === "") press(Qt.Key_Delete)
    else press(...text.split(""))
  }

  // Types into the open prompt as a user does: the identity, then Enter,
  // which goes to the server's domain where one is asked for (typed then,
  // and Enter again), else to the password; the password, then Enter. Keys
  // alone once in the identity.
  function type(identity, password, domain) {
    retype(field("Identity (user@domain)"), identity)
    press(Qt.Key_Return)
    const asked = field(Model.DOMAIN_PLACEHOLDER)
    if (asked !== null && asked.activeFocus) {
      retype(asked, domain || "")
      press(Qt.Key_Return)
    }
    retype(field("Passphrase"), password)
    press(Qt.Key_Return)
  }

  // Return in the password field, as typed there.
  function enter() {
    const box = field("Passphrase")
    if (!box.activeFocus) click(box)
    press(Qt.Key_Return)
  }

  Component.onCompleted: Qt.callLater(begin)

  function begin() {
    looksApart.setText("yes\n")
    profiles.setText("\n")
    // Closed, the panel makes no rows: NetworkManager's scans, networks
    // coming and going, their signals moving, cost it nothing.
    radio.networks.values = [eduroam, staff, house, lab]
    lab.signalStrength = 0.9
    same(panel.rows.length, 0, "closed, the panel makes no rows of the networks in range, whatever a scan brings")
    radio.networks.values = [eduroam, staff, house]
    lab.signalStrength = 0.3
    panel.open()
    when(() => !!rowItem("eduroam") && !!rowItem("staff") && !!rowItem("home"), ask, "the panel shows the two enterprise networks and a passphrase's")
  }

  function ask() {
    clickRow("eduroam")
    check(field("Identity (user@domain)") !== null && field("Passphrase") !== null, "a click on an enterprise network asks for an identity and a password")
    // The attempt takes a second: the keys are tried while it runs.
    upSleep.setText("1\n")
    start(4, test.certError("eduroam"))
    // Typed once the prompt shows, as a user does.
    shows(identityAsked, () => {
      type(" ana@Uni.it ", test.secret)
      same([panel.busy, !!panel.doing && panel.doing.scripted], [true, true], "Enter joins, through the script")
      // NetworkManager's word comes before the script ends, and waits for it.
      eduroam.connectionFailed(ConnectionFailReason.NoSecrets)
      same(panel.busy, true, "NetworkManager's reason alone does not end an enterprise join")
      panel.enterpriseEnded(panel.doing.run - 1, Model.UNCONFIRMED)
      same(panel.busy, true, "nor does the end of a join begun before it")
      shows(() => keys(news("Connecting...")), connecting, "joining: the box that says so has the keys")
    }, "the prompt shows, the identity with the keys")
  }

  // While the join runs, the keys go to the box that says so, and do
  // nothing: a w typed on, or a Return or Space with the switch under the
  // pointer, leaves Wi-Fi on, and Tab stays in the panel.
  function connecting() {
    same(patience(), Model.ENTERPRISE_PATIENCE, "the panel waits longer for an enterprise join than for another, past nmcli's own wait")
    press(Qt.Key_W, Qt.Key_R, Qt.Key_Space, Qt.Key_Return)
    same([networking.wifiEnabled, panel.busy], [true, true], "w, r, Space and Return do nothing: Wi-Fi on, the join running")
    const lever = wifiSwitch()
    lever.hovered(true)
    check(lever.hasCursor, "the pointer over the switch puts the cursor on it")
    press(Qt.Key_Return, Qt.Key_Space)
    same([networking.wifiEnabled, panel.busy], [true, true], "and Return and Space then do not turn Wi-Fi off")
    press(Qt.Key_Tab, Qt.Key_Backtab)
    same([fakeBar.switches, panel.opened], [0, true], "nor does Tab go to the next panel")
    when(() => !panel.busy, unconfirmed, "the join that fails the server's check ends")
  }

  function unconfirmed() {
    upSleep.setText("0\n")
    same(noted(), failedJoin("eduroam", "ana@Uni.it", "802-1x.system-ca-certs yes 802-1x.domain-suffix-match uni.it"), "the profile, named as still joining and with autoconnect off, checks the server against the realm's domain; the identity goes without the spaces at its ends; this attempt's lines, of wpa_supplicant's own unit as root, are read")
    const given = setsNoted()
    same(given, ["802-1x.identity=ana@Uni.it", "802-1x.password-raw=" + Model.passwordHex(test.secret), "save"], "the identity, then the password as its bytes, go to nmcli's prompt")
    check(given.length > 1 && fromHex(given[1].split("=")[1]) === test.secret, "and nmcli takes the password exactly, the spaces at its ends and all")
    check(calls.text().indexOf("pass word") < 0 && calls.text().indexOf(Model.passwordHex(test.secret)) < 0 && calls.text().indexOf("ana@Uni.it") < 0, "and neither from a command line")
    check(panel.enterprise.command.join(" ").indexOf("ana@Uni.it") < 0, "nor is the identity among the script's own arguments")
    same(panel.failure, { ssid: "eduroam", why: Model.UNCONFIRMED_TEXT, unconfirmed: true, verb: "connect" }, "a certificate wpa_supplicant refused on this card, for this network: the server could not be confirmed")
    check(said(Model.UNCONFIRMED_TEXT), "the prompt says so")
    check(said(Model.UNCHECKED_NOTE), "and says what joining without the check risks, and that it is saved so")
    check(offer() !== null && button("Edit") !== null, "offering to join without the check, or to edit")
    check(field("Passphrase") === null, "in place of the fields")
    same(profilesNow(), [], "and the profile is gone")
    shows(() => keys(news(Model.UNCONFIRMED_TEXT)), unfocused, "the box that says why has the keys")
  }

  // The prompt of <ssid> (the fields, the server's domain asked for, what
  // joining unchecked risks, the offer) taller than the 240 px the list is
  // held to: the list grows for it and shows it whole, the offer within its
  // edges, in reach; then <then>. Held to 240 px, the list showed the
  // prompt's top, the offer past its edge, and a click on it missed.
  function whole(ssid, then) {
    const prompt = rowItem(ssid)
    check(prompt !== null && prompt.height > Style.space(240), "the prompt taller than the 240 px the list is held to")
    when(() => [prompt, offer()].every(inList), then, "the prompt shown whole: it and the offer within the list's edges")
  }

  // Whether <item> is shown whole within the network list's edges.
  function inList(item) {
    const list = item ? find(surface(), one => one.askingHeight !== undefined && one.positionViewAtIndex !== undefined) : null
    if (!list) return false
    const at = item.mapToItem(list, 0, 0)
    return at.y >= 0 && at.y + item.height <= list.height
  }

  function unfocused() {
    mark = all().length
    check(!offer().activeFocus, "never the offer")
    press(Qt.Key_W, Qt.Key_Space, Qt.Key_Tab)
    same([networking.wifiEnabled, fakeBar.switches, noted().length, panel.busy, offer() !== null], [true, 0, 0, false, true], "w, Space and Tab do nothing, and take no offer")
    press(Qt.Key_Return)
    same([noted().length, panel.busy, networking.wifiEnabled], [0, false, true], "nor does a Return, with the switch under the cursor")
    check(field("Passphrase") !== null && offer() === null, "it brings the fields back, as Edit does")
    same([field("Identity (user@domain)").text, field("Passphrase").text], [" ana@Uni.it ", test.secret], "with what was typed")
    const domain = field(Model.DOMAIN_PLACEHOLDER)
    check(domain !== null && domain.text === "uni.it" && said(Model.DOMAIN_OTHER), "and the server's domain it was checked against, the realm, shown to change: the server may use another")
    check(looked().indexOf(test.listed) >= 0, "the prompt opened, the network's profiles were looked at")
    shows(fieldsAsked, () => {
      start(4, test.certError("eduroam"))
      enter()
      when(() => !panel.busy, again, "the second checked join ends")
    }, "the fields back, one with the keys")
  }

  function again() {
    check(offer() !== null, "the same server again: the offer again")
    button("Edit").clicked()
    check(field("Passphrase") !== null && offer() === null && field("Passphrase").text === test.secret, "Edit: the fields again, with what was typed")
    check(!said(Model.UNCHECKED_AGAIN) && tick().tooltipText === "Connect", "not yet chosen: nothing says the next try is unchecked")
    // Typed on once the fields have the keys, a turn after Edit shows them.
    shows(fieldsAsked, () => {
      start(4, test.certError("eduroam"))
      enter()
      when(() => !panel.busy, stays, "the third checked join ends")
    }, "Edit: the fields have the keys")
  }

  function stays() {
    check(offer() !== null && said(Model.UNCONFIRMED_TEXT) && !panel.failureShown.running, "the offer stays: the two seconds a failure shows for do not run for it")
    start(4, test.refused("eduroam"))
    offer().clicked()
    same(panel.busy, true, "taken, it joins once more")
    when(() => !panel.busy, uncheckedRefused, "the join without the check ends")
  }

  // While "Wrong password" shows, keys typed on do nothing either.
  function uncheckedRefused() {
    same(addLine(), made("eduroam", "ana@Uni.it", ""), "without the check: no trust, no domain")
    same(panel.failure, { ssid: "eduroam", why: "Wrong password", unconfirmed: false, verb: "connect" }, "a password the server refused is a wrong password")
    check(offer() === null, "with no offer")
    shows(() => keys(news("Wrong password")), () => {
      press(Qt.Key_W, Qt.Key_Space, Qt.Key_Tab)
      same([networking.wifiEnabled, fakeBar.switches, panel.failure !== null], [true, 0, true], "w, Space and Tab typed on into it do nothing")
      shows(fieldsAsked, stillUnchecked, "after two seconds, the password is asked again")
    }, "the box that says so has the keys")
  }

  // The choice holds for what was typed then, and the prompt says so.
  function stillUnchecked() {
    check(said(Model.UNCHECKED_AGAIN), "under the fields: the next try is not checked either, and why")
    const line = shown(item => item.text === Model.UNCHECKED_AGAIN)
    const box = field("Passphrase")
    check(line.y >= box.y + box.height && line.y + line.height <= line.parent.height && tick().y + tick().height <= line.y,
      "below the password and the tick, within the prompt")
    same(tick().tooltipText, "Join Without Checking", "and the tick says so")
    start(4, test.refused("eduroam"))
    enter()
    when(() => !panel.busy, () => {
      same(addLine(), made("eduroam", "ana@Uni.it", ""), "a try with what was typed then is not checked")
      shows(fieldsAsked, retyped, "the password asked again")
    }, "the second join without the check ends")
  }

  // The realm put right: checked again. NetworkManager has an earlier
  // profile of Nova's for the network, one for another, a VPN of the same
  // name, and an eduroam installer's that signs in with a certificate of
  // its own (EAP-TLS, no password: no join goes into it).
  function retyped() {
    check(said(Model.UNCHECKED_AGAIN), "still what was typed then: still said")
    retype(field("Identity (user@domain)"), "ana@uni.it")
    check(!said(Model.UNCHECKED_AGAIN) && tick().tooltipText === "Connect", "the identity changed: the choice is gone, and so is the line that said it")
    profiles.setText([
      [test.earlier, "802-11-wireless", "eduroam", "eduroam", "wpa-eap", "peap", "mschapv2", "8", "", "no", "", "yes"],
      [test.guest, "802-11-wireless", "eduroam-guest", "eduroam-guest", "wpa-eap", "peap", "mschapv2", "8", "", "no", "", "yes"],
      ["3333cccc-0000-4000-8000-000000000003", "vpn", "eduroam", "", "", "", "", "", "", "", "", "yes"],
      [test.installer, "802-11-wireless", "eduroam", "eduroam", "wpa-eap", "tls", "", "0", "/etc/eduroam/ca.pem", "no", "uni.it", "yes"]
    ].map(row => row.join("\t")).join("\n") + "\n")
    start(0, "")
    enter()
    when(() => noted().indexOf(test.up) >= 0, () => {
      same(addLine(), made("eduroam", "ana@uni.it", "802-1x.system-ca-certs yes 802-1x.domain-suffix-match uni.it"), "the next try checks the server, against the realm typed now")
      eduroam.known = true
      eduroam.connected = true
      when(() => !panel.busy, () => when(() => !panel.enterprise.running, joined, "the script ends"), "the network NetworkManager joined settles the join")
    }, "the script runs")
  }

  function joined() {
    const wifi = [test.earlier, test.guest, test.installer]
    same(noted(), [test.listed, sieve(wifi), ...reads(test.earlier), ...reads(test.installer),
      made("eduroam", "ana@uni.it", "802-1x.system-ca-certs yes 802-1x.domain-suffix-match uni.it"), "nmcli connection edit uuid U", test.cursorRead, test.up,
      "nmcli connection modify uuid U connection.id eduroam connection.autoconnect yes", test.listed, sieve(wifi.concat("U")),
      ...reads(test.earlier), "nmcli connection delete uuid " + test.earlier, ...reads(test.installer)],
      "the Wi-Fi profiles' names and SSIDs read in one call, before the join and once joined, never the VPN's, and the network's read exactly: none to take checks from; joined, named as the network, with autoconnect, and Nova's earlier one deleted")
    same(profilesNow().map(row => row[0]), [test.guest, "3333cccc-0000-4000-8000-000000000003", test.installer, "U"], "the installer's profile, the VPN and the other network's stay")
    same(profilesNow()[3].slice(0, 12), ["U", "802-11-wireless", "eduroam", "eduroam", "wpa-eap", "peap", "mschapv2", "8", "", "yes", "uni.it", "yes"], "and the join's is the network's, checked")
    same([panel.failure, field("Passphrase"), offer()], [null, null, null], "and no failure, and the prompt put away")
    eduroam.known = false
    eduroam.connected = false
    profiles.setText("\n")

    // WPA3 Enterprise asks for an identity too. Its identity has no realm.
    // The certificate errors in the journal are another card's for this
    // network, another network's on this card, and one before any line of
    // this attempt's (another join's, begun before it).
    openRow("staff", () => {
      check(field("Identity (user@domain)") !== null, "WPA3 Enterprise asks for an identity")
      start(4, ["wlp9s0: CTRL-EVENT-EAP-TLS-CERT-ERROR reason=1 depth=0 subject='/CN=x' err='unable to get local issuer certificate'",
        test.certError("staff", "wlp2s0"), test.certError("eduroam")].join("\n"))
      type("bob", "wrong", "corp.it")
      staff.connectionFailed(ConnectionFailReason.NoSecrets)
      when(() => !panel.busy, anotherCard, "the join of a second network ends")
    })
  }

  function anotherCard() {
    same(noted(), failedJoin("staff", "bob", "802-1x.system-ca-certs yes 802-1x.domain-suffix-match corp.it", 2), "with no realm: checked against the domain typed; lines that tell nothing of this attempt read once more, a moment later")
    same(panel.failure, { ssid: "staff", why: "Passphrase required", unconfirmed: false, verb: "connect" }, "no certificate error of this attempt's: NetworkManager's reason, and no offer")
    check(offer() === null, "no offer")
    shows(() => keys(field("Passphrase")), both, "asked again with the identity typed: the password has the keys")
  }

  function both() {
    check(!field("Identity (user@domain)").activeFocus, "not the identity")
    start(4, test.certError("staff") + "\n" + test.refused("staff"))
    enter()
    when(() => !panel.busy, () => {
      same(panel.failure, { ssid: "staff", why: "Wrong password", unconfirmed: false, verb: "connect" }, "both in one attempt: the password went to a server that passed the check, and was refused")
      check(offer() === null, "never an offer then")
      reopened()
    }, "the join with both lines ends")
  }

  // Closed while the failure shows (Escape does so too), and opened again:
  // a click on the row shows the fields at once, the failure gone.
  function reopened() {
    panel.close()
    panel.open()
    shows(() => said("Wrong password"), () => {
      clickRow("staff")
      check(field("Passphrase") !== null && panel.failure === null, "a click on it: the fields at once, with no failure left in their place")
      shows(() => keys(field("Identity (user@domain)")), closing, "the identity, empty, has the keys")
    }, "opened again: the row says how the join failed")
  }

  // Closed while the join runs: NetworkManager's word opens no prompt, and
  // the row says how it ended once the panel opens again.
  function closing() {
    upSleep.setText("1\n")
    start(4, test.certError("staff"))
    type("bob", "wrong", "corp.it")
    panel.close()
    staff.connectionFailed(ConnectionFailReason.NoSecrets)
    same(panel.opened, false, "the panel closes while the join runs")
    when(() => !panel.busy, () => {
      upSleep.setText("0\n")
      panel.open()
      shows(() => !!rowOf("staff"), () => {
        same(field("Passphrase"), null, "opened again: no prompt reopened behind it")
        same(panel.failure, { ssid: "staff", why: Model.UNCONFIRMED_TEXT, unconfirmed: true, verb: "connect" }, "the row says the server could not be confirmed")
        check(said(Model.UNCONFIRMED_TEXT), "on the row")
        clickRow("staff")
        check(field("Passphrase") !== null && offer() === null && panel.failure === null, "a fresh prompt: the fields, empty, and no offer, as nothing typed is left to join with")
        panel.close()
        known()
      }, "opened again, the rows shown")
    }, "the join of the closed panel ends")
  }

  // A known enterprise network whose saved secrets fail: the prompt opens
  // under it, and once it shows the offer, a click or Return on the row
  // brings back the fields, never a join of the saved profile.
  function known() {
    eduroam.known = true
    panel.open()
    panel.syncRows()
    openRow("eduroam", () => {
      same([eduroam.connects, panel.busy, !!panel.doing && panel.doing.scripted], [1, true, false], "a known network: its saved profile joined")
      eduroam.connectionFailed(ConnectionFailReason.NoSecrets)
      same([panel.busy, panel.failure && panel.failure.why], [false, "Passphrase required"], "its secrets failed: said")
      shows(identityAsked, () => {
        start(4, test.certError("eduroam"))
        type("ana@uni.it", "secret")
        when(() => !panel.busy, knownOffer, "the known network's join ends")
      }, "the prompt asks for an identity and a password")
    })
  }

  function knownOffer() {
    check(offer() !== null, "the server not confirmed: the offer")
    mark = all().length
    clickRow("eduroam")
    check(field("Passphrase") !== null && offer() === null && field("Passphrase").text === "secret", "a click on the row: the fields again, with what was typed")
    same([eduroam.connects, panel.busy, noted().length], [1, false, 0], "and no join of the saved profile")
    start(4, test.certError("eduroam"))
    enter()
    when(() => !panel.busy, () => shows(() => keys(news(Model.UNCONFIRMED_TEXT)), () => {
      press(Qt.Key_Return)
      check(field("Passphrase") !== null && offer() === null, "Return: the fields again")
      same([eduroam.connects, panel.busy], [1, false], "and no join of the saved profile either")
      panel.close()
      eduroam.known = false
      psk()
    }, "the box that says why has the keys"), "the known network's second join ends")
  }

  // Another join under way, a panel's on another screen (holding the
  // user's join lock, in their runtime dir, as one does): the row says so,
  // and nothing is asked of NetworkManager.
  // It says when it holds the lock.
  Process {
    id: holder
    property bool holds: false
    command: ["flock", Quickshell.env("XDG_RUNTIME_DIR") + "/nova-join-enterprise.lock", "sh", "-c", "echo held; sleep 3"]
    stdout: SplitParser { onRead: holder.holds = true }
  }

  function busyJoin() {
    holder.running = true
    when(() => holder.holds, () => {
      panel.open()
      panel.syncRows()
      openRow("staff", () => {
        start(0, "")
        type("bob@corp.it", "secret")
        when(() => !panel.busy, () => {
          same(panel.failure && panel.failure.why, Model.BUSY_TEXT, "another join under way: said")
          same(noted().filter(line => line.startsWith("nmcli") || line.startsWith("journalctl")), [], "and nothing asked of NetworkManager or the journal")
          panel.close()
          when(() => !holder.running, serverDomain, "the other join ends")
        }, "the join that found another under way ends")
      })
    }, "another join holds the lock")
  }

  // An identity with no realm: the prompt asks for the server's domain
  // under it, once the keys leave it (Enter or Tab), and says why; with no
  // domain, nothing is joined, the keys go back to it, and the one way on
  // without it is offered; typed, it is matched as a realm is.
  function serverDomain() {
    panel.open()
    panel.syncRows()
    openRow("staff", () => {
      const domain = () => field(Model.DOMAIN_PLACEHOLDER)
      const nothingJoined = () => [panel.busy, noted().filter(line => line.startsWith("nmcli") || line.startsWith("journalctl"))]
      start(4, test.refused("staff"))
      press(..."bob".split(""))
      check(domain() === null, "while the identity is typed, no domain asked for")
      press(Qt.Key_Tab)
      check(domain() !== null && domain().activeFocus, "the identity has no realm: Tab goes to the server's domain")
      check(said(Model.DOMAIN_NEEDED) && offer() === null, "which says it is needed, no offer yet")
      press(Qt.Key_Return)
      check(field("Passphrase").activeFocus, "Enter, the domain left empty: the password")
      press(..."pw".split(""), Qt.Key_Return)
      same(nothingJoined(), [false, []], "with no domain, Enter joins nothing")
      shows(() => keys(domain()), () => {
        check(offer() !== null && said(Model.UNCHECKED_NOTE) && button("Edit") === null, "the one way on without it offered: Join Without Checking, and what it means")
        press(..."corp".split(""))
        check(said(Model.DOMAIN_WRONG) && offer() !== null, "no domain name: said, and still offered")
        click(tick())
        same(nothingJoined(), [false, []], "nor does the tick join")
        shows(() => keys(domain()), () => {
          press(...".IT.".split(""))
          check(!said(Model.DOMAIN_WRONG) && !said(Model.DOMAIN_NEEDED) && offer() === null, "a domain name: no line, no offer")
          press(Qt.Key_Down, Qt.Key_Return)
          when(() => !panel.busy && noted().length > 0, () => {
            same(addLine(), made("staff", "bob", "802-1x.system-ca-certs yes 802-1x.domain-suffix-match corp.it"), "the server checked against the domain typed, as a realm is")
            panel.close()
            passwordFirst()
          }, "the join with a domain typed ends")
        }, "the keys back in the domain")
      }, "and the keys go to the domain")
    })
  }

  // The password typed first, then an identity with no realm, then the
  // tick: the domain was never asked for, and nothing is joined till it is.
  function passwordFirst() {
    panel.open()
    panel.syncRows()
    openRow("staff", () => {
      start(4, test.refused("staff"))
      retype(field("Passphrase"), "pw")
      retype(field("Identity (user@domain)"), "bob")
      click(tick())
      same([panel.busy, noted().length], [false, 0], "the password first, then the identity: the tick joins nothing")
      shows(() => keys(field(Model.DOMAIN_PLACEHOLDER)), () => {
        panel.close()
        realmTakenAway()
      }, "the domain is asked for, with the keys")
    })
  }

  // An identity with a realm, its realm then taken away: nothing joined.
  function realmTakenAway() {
    panel.open()
    panel.syncRows()
    openRow("staff", () => {
      start(4, test.refused("staff"))
      retype(field("Identity (user@domain)"), "bob@uni.it")
      retype(field("Passphrase"), "pw")
      retype(field("Identity (user@domain)"), "bob")
      click(tick())
      same([panel.busy, noted().length], [false, 0], "bob@uni.it made bob: the tick joins nothing")
      shows(() => keys(field(Model.DOMAIN_PLACEHOLDER)), () => whole("staff", () => {
        click(offer())
        when(() => !panel.busy && noted().length > 0, () => {
          same(addLine(), made("staff", "bob", ""), "Join Without Checking: joined so, by the user's choice")
          realmAfter()
        }, "the join without the check ends")
      }), "the domain is asked for, with the keys")
    })
  }

  // The identity given a realm: the domain is no longer asked for, and the
  // realm is what is checked.
  function realmAfter() {
    shows(fieldsAsked, () => {
      retype(field("Identity (user@domain)"), "bob@lab.corp.it")
      check(field(Model.DOMAIN_PLACEHOLDER) === null, "an identity with a realm: no domain asked for")
      start(4, test.refused("staff"))
      enter()
      when(() => !panel.busy, () => {
        same(addLine(), made("staff", "bob@lab.corp.it", "802-1x.system-ca-certs yes 802-1x.domain-suffix-match lab.corp.it"), "the realm checked, not the domain typed before")
        panel.close()
        vanished()
      }, "the join with a realm ends")
    }, "asked again")
  }

  // The network missing from a scan while its join runs: the join goes on,
  // and the action waits for its script to tell how it went.
  function vanished() {
    panel.open()
    panel.syncRows()
    openRow("staff", () => {
      upSleep.setText("1\n")
      start(0, "")
      type("bob@corp.it", "secret")
      when(() => noted().indexOf(test.up) >= 0, () => {
        radio.networks.values = [eduroam, house]
        when(() => !rowOf("staff"), () => {
          same([panel.busy, noted().some(line => line.startsWith("nmcli connection delete"))], [true, false],
            "the network missing from a scan mid-join: the join still under way, its profile kept")
          when(() => !panel.busy, () => {
            upSleep.setText("0\n")
            check(noted().indexOf("nmcli connection modify uuid U connection.id staff connection.autoconnect yes") >= 0, "the script joined it")
            same([panel.failure, field("Passphrase") === null], [null, true], "joined, the action is over, the network still missing, and the prompt put away")
            radio.networks.values = [eduroam, staff, house]
            shows(() => !!rowOf("staff"), joinedNotUp, "the network back in range, its row shown")
          }, "the join ends")
        }, "the network missing from a scan: its row gone")
      }, "the script runs")
    })
  }

  // The script joined, and the network, in range, is not connected (the
  // link gone on to another by then): the action is over at once, not at
  // the end of the panel's patience.
  function joinedNotUp() {
    openRow("staff", () => {
      start(0, "")
      type("bob@corp.it", "secret")
      when(() => noted().indexOf("nmcli connection modify uuid U connection.id staff connection.autoconnect yes") >= 0, () => {
        when(() => !panel.busy, () => {
          same([panel.failure, field("Passphrase") === null, patience(), staff.connected], [null, true, 0, false],
            "joined, the network not connected: the action over, with no failure, the prompt put away")
          when(() => !panel.enterprise.running, () => shows(() => !!rowOf("staff"), pastSignIn, "the rows shown"), "the script ends")
        }, "the action is over once the script joined")
      }, "the script joins")
    })
  }

  // nmcli gave up waiting with the card past the sign-in, on this join's
  // profile: the script keeps it for NetworkManager to finish, the row says
  // the join timed out, and once the network joins, that goes, and the
  // prompt with it.
  function pastSignIn() {
    openRow("staff", () => {
      device.setText("GENERAL.STATE:70 (connecting (getting IP configuration))\nGENERAL.CON-UUID:" + test.uuid + "\n")
      start(3, "")
      type("bob@corp.it", "secret")
      when(() => !panel.busy, () => {
        same(panel.failure && panel.failure.why, Wifi.TIMED_OUT.connect, "nmcli gave up waiting: said")
        check(noted().indexOf("nmcli connection modify uuid U connection.id staff connection.autoconnect yes") >= 0
          && noted().indexOf("nmcli connection delete uuid U") < 0, "past the sign-in, on this join's profile: kept, as the network's")
        staff.connected = true
        // The rows are taken as the network joins (its connected), and with
        // them the prompt and the failure it no longer needs.
        same([panel.failure, field("Passphrase") === null, field("Identity (user@domain)") === null, news(Wifi.TIMED_OUT.connect) === null], [null, true, true, true],
          "the network joined after all: no failure, and the prompt put away")
        check(said("Connected"), "the row says it is connected")
        staff.connected = false
        device.setText("\n")
        panel.close()
        otherDomain()
      }, "the timed-out join ends")
    })
  }

  // A passphrase's prompt: the same while its join runs, and while its
  // failure shows.
  function psk() {
    panel.open()
    panel.syncRows()
    openRow("home", () => {
      check(field("Passphrase") !== null && field("Identity (user@domain)") === null, "a passphrase's network asks for a passphrase alone")
      retype(field("Passphrase"), "hunter22")
      press(Qt.Key_Return)
      same([house.psks, panel.busy, patience()], [1, true, Wifi.PATIENCE], "Enter joins with it, waiting as long as for any other action")
      shows(() => keys(news("Connecting...")), () => {
        wifiSwitch().hovered(true)
        press(Qt.Key_W, Qt.Key_Return, Qt.Key_Space, Qt.Key_Tab)
        same([networking.wifiEnabled, panel.busy, fakeBar.switches], [true, true, 0], "w, Return and Space with the switch under the pointer, and Tab, do nothing")
        house.connectionFailed(ConnectionFailReason.WifiAuthTimeout)
        same(panel.failure && panel.failure.why, "Wrong password", "a wrong passphrase: said")
        shows(() => keys(news("Wrong password")), () => {
          press(Qt.Key_W, Qt.Key_Space, Qt.Key_Tab)
          same([networking.wifiEnabled, fakeBar.switches, house.psks], [true, 0, 1], "and keys typed on into it do nothing")
          when(() => field("Passphrase") !== null, () => {
            panel.close()
            busyJoin()
          }, "after two seconds, the passphrase is asked again")
        }, "the box that says so has the keys")
      }, "joining: the box that says so has the keys")
    })
  }
  // The realm not the server's domain (bob@lab.corp.it, whose server is
  // radius.corp.it): once the server could not be confirmed, its domain
  // shows, the realm in it, to change, and one typed wins over the realm.
  function otherDomain() {
    profiles.setText("\n")
    panel.open()
    panel.syncRows()
    openRow("staff", () => {
      start(4, test.certError("staff"))
      type("bob@lab.corp.it", "secret")
      when(() => !panel.busy, () => {
        same(addLine(), made("staff", "bob@lab.corp.it", "802-1x.system-ca-certs yes 802-1x.domain-suffix-match lab.corp.it"), "checked against the realm, as nothing else was typed")
        check(offer() !== null && button("Edit") !== null, "not confirmed: the offer, and Edit")
        click(button("Edit"))
        const box = field(Model.DOMAIN_PLACEHOLDER)
        check(box !== null && box.text === "lab.corp.it", "Edit: the server's domain shows, the realm in it")
        check(said(Model.DOMAIN_OTHER), "saying the server may use another domain")
        retype(field(Model.DOMAIN_PLACEHOLDER), "Corp.IT")
        start(4, test.refused("staff"))
        enter()
        when(() => !panel.busy && addLine() !== "", () => {
          same(addLine(), made("staff", "bob@lab.corp.it", "802-1x.system-ca-certs yes 802-1x.domain-suffix-match corp.it"), "the domain typed wins over the realm")
          panel.close()
          mailIdentity()
        }, "the join checked against the domain typed ends")
      }, "the join checked against the realm ends")
    })
  }

  // A mail address for the identity: its domain says nothing of the
  // network's server, and the server's domain is asked for, saying why.
  function mailIdentity() {
    panel.open()
    panel.syncRows()
    openRow("staff", () => {
      retype(field("Identity (user@domain)"), "bob@gmail.com")
      press(Qt.Key_Tab)
      const box = field(Model.DOMAIN_PLACEHOLDER)
      check(box !== null && box.activeFocus && box.text === "", "a mail address: Tab goes to the server's domain, empty")
      check(said(Model.DOMAIN_MAIL), "which says a mail address's domain is not the network's")
      press(..."corp.it".split(""), Qt.Key_Return)
      check(field("Passphrase").activeFocus, "Enter: the password")
      start(4, test.refused("staff"))
      press(..."pw".split(""), Qt.Key_Return)
      when(() => !panel.busy && addLine() !== "", () => {
        same(addLine(), made("staff", "bob@gmail.com", "802-1x.system-ca-certs yes 802-1x.domain-suffix-match corp.it"), "checked against the domain typed, never the mail service's")
        panel.close()
        tooBroad()
      }, "the join with a mail address ends")
    })
  }

  // A domain too broad to check against, a public suffix (anyone can have
  // a domain under co.uk, and a certificate for it): the script joins
  // nothing, and the prompt asks for the domain again, saying why.
  function tooBroad() {
    panel.open()
    panel.syncRows()
    openRow("staff", () => {
      start(4, test.refused("staff"))
      type("bob@co.uk", "pw")
      when(() => !panel.busy, () => {
        same(noted().filter(line => line.startsWith("nmcli") || line.startsWith("journalctl")), [], "too broad: nothing asked of NetworkManager or the journal")
        const box = field(Model.DOMAIN_PLACEHOLDER)
        check(box !== null && box.text === "co.uk", "the server's domain shows, the realm in it")
        check(said(Model.DOMAIN_SHARED) && panel.failure === null && offer() === null, "saying it is too broad, with no failure and no offer")
        when(() => !!field(Model.DOMAIN_PLACEHOLDER) && field(Model.DOMAIN_PLACEHOLDER).activeFocus, () => {
          retype(field(Model.DOMAIN_PLACEHOLDER), "ox.ac.uk")
          check(!said(Model.DOMAIN_SHARED), "another domain typed: the line goes")
          enter()
          when(() => !panel.busy && addLine() !== "", () => {
            same(addLine(), made("staff", "bob@co.uk", "802-1x.system-ca-certs yes 802-1x.domain-suffix-match ox.ac.uk"), "checked against the domain typed")
            panel.close()
            cancelled()
          }, "the join checked against a school's domain ends")
        }, "the domain has the keys")
      }, "the join with a public suffix ends")
    })
  }

  // Escape while the join runs: the join stopped, its profile taken away,
  // and nothing said of it.
  function cancelled() {
    profiles.setText("\n")
    panel.open()
    panel.syncRows()
    openRow("staff", () => {
      upSleep.setText("3\n")
      start(0, "")
      type("bob@corp.it", "secret")
      when(() => noted().indexOf(test.up) >= 0, () => {
        check(news("Connecting...") !== null && news("Connecting...").activeFocus, "joining: the box that says so has the keys")
        press(Qt.Key_Escape)
        same([field("Passphrase"), field("Identity (user@domain)"), panel.opened], [null, null, true], "Escape puts the prompt away, the panel still open")
        when(() => !panel.busy, () => {
          upSleep.setText("0\n")
          same(panel.failure, null, "the join stopped: nothing said of it")
          check(noted().indexOf("nmcli connection delete uuid U") > noted().indexOf(test.up), "its profile taken away")
          check(!noted().some(line => line.startsWith("nmcli connection modify")), "never joined")
          same(profilesNow(), [], "and none left")
          installed()
        }, "the join stopped ends")
      }, "the script runs")
    })
  }

  // A profile of anything else's for the network that checks its server
  // (an installer's: its school's certificate, a file of the user's, the
  // server's name matched, TTLS with PAP, an outer identity of its own),
  // and one that checks too little. An identity of another realm's: Nova's
  // own check, against that realm. Of the installer's realm: no domain
  // asked for, no offer, and the prompt says the join checks the server as
  // the saved settings do, and that the other stays; the join makes Nova's
  // own profile with the installer's checks, methods and outer identity,
  // the installer's never changed; those checks failed, nothing weaker is
  // offered, and the prompt says how to go on.
  function installed() {
    panel.close()
    caFile.setText("a certificate\n")
    profiles.setText(test.installedRows.map(row => row.join("\t")).join("\n") + "\n")
    panel.open()
    panel.syncRows()
    openRow("eduroam", () => {
      when(() => mentions(Model.OTHER_UNCHECKED), () => {
        retype(field("Identity (user@domain)"), "bob@corp.it")
        press(Qt.Key_Tab)
        check(!mentions(Model.SAVED_NOTE) && field(Model.DOMAIN_PLACEHOLDER) === null && field("Passphrase").activeFocus,
          "an identity of another realm's: the saved settings are none of its, its realm is checked, the password next")
        retype(field("Identity (user@domain)"), "ana@uni.it")
        press(Qt.Key_Tab)
        check(mentions(Model.SAVED_NOTE) && field(Model.DOMAIN_PLACEHOLDER) === null && field("Passphrase").activeFocus,
          "of the installer's realm: checked as its saved settings do, no domain asked for, the password next")
        check(offer() === null, "and no offer")
        retype(field("Passphrase"), test.secret)
        start(4, test.certError("eduroam"))
        press(Qt.Key_Return)
        when(() => !panel.busy, installedUnconfirmed, "the join with the installer's checks ends")
      }, "the prompt says the other profile checks too little")
    })
  }

  // The installer's profile, and one of anything else's that checks too
  // little, as the stub keeps them.
  readonly property var installedRows: [
    [test.installer, "802-11-wireless", "eduroam (uni)", "eduroam", "wpa-eap", "ttls", "pap", "0", test.home + "/ca.pem", "no", "", "yes",
      "802-1x.altsubject-matches=DNS:radius.uni.it;802-1x.anonymous-identity=anon@uni.it;802-1x.identity=old@uni.it"],
    [test.other, "802-11-wireless", "eduroam-old", "eduroam", "wpa-eap", "ttls", "pap", "0", "", "no", "", "yes"]
  ]

  function installedUnconfirmed() {
    const wifi = [test.installer, test.other]
    const taken = "nmcli connection add type wifi con-name eduroam (joining) ssid eduroam connection.uuid U connection.autoconnect no wifi-sec.key-mgmt wpa-eap 802-1x.eap ttls 802-1x.phase2-auth pap 802-1x.anonymous-identity anon@uni.it 802-1x.auth-timeout 8 802-1x.ca-cert " + test.home + "/.local/share/nova/wifi-certificates/U.crt 802-1x.altsubject-matches DNS:radius.uni.it"
    same(noted(), [test.listed, sieve(wifi), ...reads(test.installer), ...reads(test.other), taken, "nmcli connection edit uuid U",
      test.cursorRead, test.up, test.linesRead, "nmcli connection delete uuid U", test.listed, sieve(wifi), ...reads(test.installer), ...reads(test.other)],
      "a profile of Nova's own made with the installer's checks, methods and outer identity, joined, and taken away; the installer's read alone")
    same(setsNoted(), ["802-1x.identity=ana@uni.it", "802-1x.password-raw=" + Model.passwordHex(test.secret), "save"], "the identity and password typed set in Nova's own")
    same(profilesNow(), test.installedRows, "both profiles as they were")
    same(panel.failure, { ssid: "eduroam", why: Model.UNCONFIRMED_TEXT, unconfirmed: false, verb: "connect" }, "not confirmed by the checks taken: said")
    check(offer() === null && button("Edit") === null, "with no offer to join without them")
    shows(fieldsAsked, () => {
      check(offer() === null && field(Model.DOMAIN_PLACEHOLDER) === null && mentions(Model.SAVED_FAILED) && !mentions(Model.SAVED_NOTE),
        "asked again: no domain, no offer, and how to go on: forget the network, to join with Nova's own check")
      savedGone()
    }, "the password asked again")
  }

  // The installer's profile gone by the time of the join (forgotten
  // elsewhere, after the look): the script finds no checks to take and no
  // domain, and does nothing (Model.NEEDS_DOMAIN); the prompt asks for the
  // server's domain, the realm in it, saying the saved settings are gone,
  // with no failure, and looks at the network's profiles anew; Enter checks
  // the server against it.
  function savedGone() {
    profiles.setText("\n")
    start(0, "")
    const looks = looked().length
    enter()
    when(() => !panel.busy, () => {
      same(noted(), [test.listed], "no checks to take, and no domain: nothing done")
      when(() => !!field(Model.DOMAIN_PLACEHOLDER) && field(Model.DOMAIN_PLACEHOLDER).activeFocus && looked().length > looks, () => {
        same(field(Model.DOMAIN_PLACEHOLDER).text, "uni.it", "the server's domain asked for, the realm in it, with the keys")
        check(said(Model.SAVED_GONE) && panel.failure === null && offer() === null, "saying the saved settings are gone, with no failure and no offer")
        check(!mentions(Model.SAVED_NOTE) && !mentions(Model.SAVED_FAILED), "and nothing more of their checks")
        start(0, "")
        enter()
        when(() => !panel.busy && addLine() !== "", () => {
          same(addLine(), made("eduroam", "ana@uni.it", "802-1x.system-ca-certs yes 802-1x.domain-suffix-match uni.it"), "Nova's own check then, against the domain")
          panel.close()
          profiles.setText("\n")
          listeners()
        }, "the join checked against the domain ends")
      }, "the domain has the keys, and the network's profiles are looked at anew")
    }, "the join with the saved settings gone ends")
  }

  // Each network in range has a listener of the panel's for NetworkManager's
  // word: one coming makes its own, one going takes its own, and the rest
  // are kept as they are, not made anew.
  function listeners() {
    const listening = panel.data.find(child => typeof child.objectAt === "function" && child.count !== undefined && child.delegate !== undefined)
    const before = [0, 1, 2].map(i => listening.objectAt(i))
    check(listening.count === 3 && before[0].target === eduroam && before[1].target === staff && before[2].target === house, "a listener a network in range")
    radio.networks.values = [eduroam, staff, house, lab]
    when(() => listening.count === 4, () => {
      check(listening.objectAt(3).target === lab, "a network come: a listener for it")
      check(before.every((listener, i) => listening.objectAt(i) === listener), "and the others kept, not made anew")
      radio.networks.values = [eduroam, house]
      when(() => listening.count === 2, () => {
        check(listening.objectAt(0) === before[0] && listening.objectAt(1) === before[2], "a network gone: its listener alone goes")
        radio.networks.values = [eduroam, staff, house]
        when(() => listening.count === 3, busyClick, "the network back: its listener made")
      }, "a network gone: a listener less")
    }, "a network come: a listener more")
  }

  // A click on another row while a join runs does nothing: the rows'
  // pointer is off till it ends.
  function busyClick() {
    panel.open()
    panel.syncRows()
    openRow("staff", () => {
      upSleep.setText("1\n")
      start(0, "")
      type("bob@corp.it", "secret")
      same(panel.busy, true, "Enter joins")
      shows(() => keys(news("Connecting...")), () => {
        clickRow("home")
        same([panel.busy, field("Passphrase"), house.psks], [true, null, 1], "a click on another row while it runs: no prompt of its, the join still under way")
        check(news("Connecting...") !== null, "still saying so")
        when(() => !panel.busy, () => {
          upSleep.setText("0\n")
          panel.close()
          finish()
        }, "the join ends")
      }, "joining: the box that says so has the keys")
    })
  }
}
