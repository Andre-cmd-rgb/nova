// stub: bin/nmcli nmcli
// platform: wayland
import QtQuick
import QtTest
import Quickshell
import Quickshell.Networking
import "plugins/panels/network"

// The network panel's prompt and the keys, on a list long enough to
// scroll: the real Panel.qml on a fake bar, with a stand-in for
// NetworkManager's radio and its networks, and key presses (QtTest's) to the
// panel's window, as the platform gives them. What is checked: the keys
// stay where the user types, at the same place, though a scan makes the
// rows anew, and a scan that changes no bars makes none; Up and Down go
// between the fields, never to another row; Escape puts the prompt away
// even once its row has gone from range; Wi-Fi turned off puts it away; a
// failure shows for two seconds, however often the rows are made anew
// meanwhile; a network whose row is scrolled out of the list is still
// heard. A prompt is opened by a click on its row, as a user opens one; an
// enterprise network's has the panel look at its profiles
// (bin/join-enterprise look), with nmcli a stub, so that no
// NetworkManager of the machine's is reached. network-enterprise-test takes
// joins through the rest. Each step waits for what it acts on: the box that
// is to have the keys has them (the prompt hands them on a turn later), or
// the rows as they are to be, and a frame drawn after, which lays them out.
// The failure's two seconds are the behaviour: the rows are made anew 1.2 s
// into them, and the panel's timer for them starts once, and ends before a
// timer of 2.6 s started with it; started again with the rows, it would end
// at 3.2 s, after that one. The three are started in the order they are due
// (the rows' 1.2 s, the two seconds, the 2.6 s): Qt ends timers in the order
// they are due, but those that one late tick finds due together, on a
// loaded machine whose event loop stalled, in the order they were started.
// So the only time measured is a lower bound: the passphrase is asked again
// no sooner than 1.9 s after the failure (a coarse timer ends 5% early at
// most).
ShellRoot {
  id: test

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

  component FakeNetwork: QtObject {
    property string name: ""
    property bool connected: false
    property bool known: false
    property bool stateChanging: false
    property real signalStrength: 0.5
    property int security: WifiSecurityType.Wpa2Psk
    property int psks: 0
    signal connectionFailed(int reason)
    function connect() {}
    function connectWithPsk(psk) { psks++ }
    function disconnect() {}
    function forget() {}
  }

  FakeNetwork { id: staff; name: "staff"; signalStrength: 0.9; security: WifiSecurityType.Wpa2Eap }
  FakeNetwork { id: house; name: "home"; signalStrength: 0.85 }
  FakeNetwork { id: far; name: "far"; signalStrength: 0.2 }

  // Enough networks that the list scrolls, and that a row scrolled away is
  // no longer made (past the list's cache of rows beyond its ends).
  readonly property var others: Array.from({ length: 37 }, (_, i) => i + 1).map(n => nearby.createObject(test, { name: "net" + n, signalStrength: 0.3 + n / 100 }))
  Component { id: nearby; FakeNetwork {} }

  readonly property var all: [staff, house, far].concat(others)

  QtObject {
    id: radio
    property string name: "wlp9s0"
    property int type: DeviceType.Wifi
    property bool connected: false
    property bool scannerEnabled: false
    // A list model, as Quickshell's.
    property ScriptModel networks: ScriptModel { values: test.all }
  }

  QtObject {
    id: networking
    property int backend: NetworkBackendType.NetworkManager
    property var devices: ({ values: [radio] })
    property int connectivity: NetworkConnectivity.Unknown
    property bool wifiEnabled: true
  }

  property Panel panel: Panel { bar: test.fakeBar; networking: networking }

  // Key presses to the panel's window (the window this TestCase is in: a
  // headless compositor has no keyboard to give a layer surface the focus);
  // its helpers only, run by no test runner.
  TestCase {
    id: input
    name: "input"
    when: false
  }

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

  // The rows made anew 1.2 s into a failure's two seconds: when, in them,
  // is the case under test (a timer of the row's would start again then).
  Timer {
    id: midway
    interval: 1200
    onTriggered: {
      test.rowsInTime = test.panel.failureShown.running
      test.rescan(far)
    }
  }
  property bool rowsInTime: false

  // Started with the failure's two seconds, a moment after them: they end
  // before it, unless started again on the way (header). The rows' timer is
  // started before both.
  Timer {
    id: yardstick
    interval: 2600
  }

  // When the failure showed, and when it went, and whether the yardstick
  // was still running then; how often the panel's two seconds started, and
  // how often they ran out.
  property double failedAt: 0
  property double askedAt: 0
  property bool beforeYardstick: false
  property int starts: 0
  property int ends: 0
  Connections {
    target: test.panel.failureShown
    function onRunningChanged() {
      if (test.panel.failureShown.running) test.starts++
    }
    function onTriggered() { test.ends++ }
  }
  Connections {
    target: test.panel
    function onFailureChanged() {
      if (test.panel.failure) {
        test.failedAt = Date.now()
      } else {
        test.askedAt = Date.now()
        test.beforeYardstick = yardstick.running
      }
    }
  }

  // The panel's PanelSurface while it is made: from its opening until it
  // has faded out (Ui/Panel.qml).
  function surface() {
    return panel.surfaceItem
  }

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

  function identity() {
    return field("Identity (user@domain)")
  }

  function secret() {
    return field("Passphrase")
  }

  function rowOf(ssid) {
    return panel.rows.find(row => row.ssid === ssid)
  }

  // The row of network <ssid> as the list shows it, or null.
  function rowItem(ssid) {
    return shown(item => item.ssid === ssid && item.row !== undefined && item.index !== undefined)
  }

  // A click on the row of <ssid>, near its top, on its name, once the list
  // shows it, where it is drawn (Qt Quick lays out a list once a frame, as
  // it polishes it: a click mapped before then lands where the row was);
  // then <then>, once a field of its prompt has the keys and a frame has
  // been drawn after.
  function openRow(ssid, then) {
    when(() => rowItem(ssid) !== null, () => {
      const row = rowItem(ssid)
      const window = surface().contentItem
      if (input.parent !== window) input.parent = window
      for (let up = row; up; up = up.parent) if (typeof up.forceLayout === "function") up.forceLayout()
      input.mouseClick(row, row.width / 3, 10)
      shows(() => shown(item => item.placeholderText !== undefined && item.activeFocus) !== null, then, "the prompt of " + ssid + " has the keys")
    }, "the list shows " + ssid)
  }

  // The list of networks, and the header's Wi-Fi switch.
  function list() {
    return shown(item => item.keyNavigationEnabled !== undefined && item.model !== undefined)
  }

  function wifiSwitch() {
    return shown(item => typeof item.toggled === "function" && typeof item.hovered === "function" && item.hasCursor !== undefined)
  }

  // Presses each key (a Qt.Key_ value, or a character), and lets it go.
  function press(...keys) {
    const window = surface().contentItem
    if (input.parent !== window) input.parent = window
    for (const key of keys) input.keyClick(key)
  }

  function typeKeys(text) {
    press(...text.split(""))
  }

  // A scan that moves a network by a little, within its bars and its place
  // (net37's, 67 to 68: still four bars, the strongest of the others).
  function nudge(network) {
    network.signalStrength += 0.01
    panel.syncRows()
  }

  // A scan that changes a row: <network> by two bars, and past others.
  function rescan(network) {
    network.signalStrength = network.signalStrength < 0.4 ? 0.5 : 0.2
    panel.syncRows()
  }

  Component.onCompleted: Qt.callLater(begin)

  function begin() {
    panel.open()
    when(() => panel.rows.length === 40, kept, "the panel lists the networks")
  }

  // Typing an identity while scans come.
  function kept() {
    check(list().interactive, "the list is long enough to scroll")
    openRow("staff", () => {
      check(identity() !== null && identity().activeFocus, "an enterprise network's prompt: the identity has the keys")
      typeKeys("ana")
      same(identity().text, "ana", "typed")
      const before = identity()
      const rows = panel.rows
      nudge(others[others.length - 1])
      // The rows would be made anew as they are taken, and laid out by the
      // next frame.
      shows(() => true, () => {
        check(panel.rows === rows && identity() === before && before.activeFocus, "a scan that changes no bars: the rows not made anew, the keys where they were")
        rescan(far)
        shows(() => identity() !== before && keys(identity()), () => {
          check(!secret().activeFocus, "a row changed: the rows are made anew, and the keys stay in the identity, half typed")
          typeKeys("@uni.it")
          same([identity().text, secret().text], ["ana@uni.it", ""], "where the rest of it goes")
          identity().cursorPosition = 3
          const was = identity()
          rescan(far)
          shows(() => identity() !== was && keys(identity()), () => {
            typeKeys("x")
            same(identity().text, "anax@uni.it", "at the same place in it")
            upDown()
          }, "made anew again, the identity has the keys")
        }, "a row changed: the rows made anew, the identity with the keys")
      }, "a frame after the scan")
    })
  }

  // Up and Down between the fields, and no further: the list's own row, its
  // current one, stays.
  function upDown() {
    const row = list().currentIndex
    const moved = []
    const step = (key, field, what) => {
      press(key)
      check(field().activeFocus, what)
      moved.push(list().currentIndex)
    }
    step(Qt.Key_Down, secret, "Down: the password")
    step(Qt.Key_Down, secret, "Down again: still the password, never another row")
    step(Qt.Key_Up, identity, "Up: the identity")
    step(Qt.Key_Up, identity, "Up again: still the identity")
    same(moved, [row, row, row, row], "the list's current row as it was, after each key")
    gone()
  }

  // The asking network gone from range: no field is left to take Escape.
  function gone() {
    radio.networks.values = test.all.filter(n => n !== staff)
    shows(() => identity() === null, () => {
      press(Qt.Key_Escape)
      radio.networks.values = test.all
      // Its row back, laid out: the prompt would be under it.
      shows(() => !!rowOf("staff"), () => {
        same([identity() === null, panel.opened], [true, true], "Escape put the prompt away, the panel still open")
        press(Qt.Key_Escape)
        same(panel.opened, false, "and Escape again closes the panel")
        wifiOff()
      }, "the network back, its row shown")
    }, "the network gone: its prompt with it, for now")
  }

  // Wi-Fi turned off with a prompt open.
  function wifiOff() {
    panel.open()
    panel.syncRows()
    openRow("home", () => {
      check(secret() !== null, "a passphrase's prompt")
      wifiSwitch().toggled()
      same(networking.wifiEnabled, false, "Wi-Fi turned off")
      wifiSwitch().toggled()
      shows(() => secret() === null, failed, "the prompt went with it")
    })
  }

  // A failure's two seconds, the rows made anew in the middle of them.
  function failed() {
    openRow("home", () => {
      check(secret().activeFocus, "a passphrase's prompt: the passphrase has the keys")
      typeKeys("hunter22")
      press(Qt.Key_Return)
      failedOn()
    })
  }

  function failedOn() {
    same([house.psks, panel.busy], [1, true], "Enter joins")
    askedAt = 0
    starts = 0
    ends = 0
    rowsInTime = false
    // Started in the order they are due, which is the order a stalled
    // event loop ends them in (header).
    midway.restart()
    house.connectionFailed(ConnectionFailReason.WifiAuthTimeout)
    same(panel.failure && panel.failure.why, "Wrong password", "a wrong passphrase: said")
    const twoSeconds = panel.failureShown
    yardstick.restart()
    when(() => askedAt > 0 && !midway.running, () => {
      same([rowsInTime, starts, ends, beforeYardstick, panel.failureShown === twoSeconds], [true, 1, 1, true, true],
        "the rows made anew in the middle of the two seconds, which go on: started once, run out before 2.6 s")
      // A coarse timer may end 5% early, and late by as much as the machine
      // is loaded: no sooner than two seconds, how much later is not asked.
      const after = askedAt - failedAt
      check(after >= 1900, "the passphrase asked again two seconds after the failure (" + after + " ms)")
      shows(() => keys(secret()), () => {
        panel.close()
        scrolledAway()
      }, "the passphrase has the keys")
    }, "the passphrase asked again")
  }

  // A join whose row is scrolled out of the list, so that it is no longer
  // made: NetworkManager's word still reaches the panel.
  function scrolledAway() {
    far.signalStrength = 0.2
    panel.open()
    panel.syncRows()
    shows(() => list() !== null && list().count === 40, () => {
      list().positionViewAtEnd()
      openRow("far", () => {
        check(secret() !== null && secret().activeFocus, "far, last in the list: its prompt")
        typeKeys("hunter22")
        press(Qt.Key_Return)
        same([far.psks, panel.busy], [1, true], "Enter joins")
        // A list keeps its current row made however far it scrolls, and the
        // click made far's the current one: the current row taken back to
        // the top's, so that far's is made no more.
        list().currentIndex = 0
        list().positionViewAtBeginning()
        shows(() => find(surface(), item => item.ssid === "far" && item.row !== undefined) === null, () => {
          far.connectionFailed(ConnectionFailReason.WifiAuthTimeout)
          same([panel.busy, panel.failure && panel.failure.why], [false, "Wrong password"], "its failure still heard: said")
          far.connected = true
          same(panel.failure, null, "and its network joined after all: the failure goes")
          same(rowOf("far") && rowOf("far").connected, true, "the rows say it is connected")
          far.connected = false
          panel.close()
          finish()
        }, "scrolled to the top: far's row is no longer made")
      })
    }, "opened again, the rows laid out")
  }
}
