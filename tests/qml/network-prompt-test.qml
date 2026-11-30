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
// meanwhile. network-enterprise-test takes joins through the rest.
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

  // Enough networks that the list scrolls.
  readonly property var others: [1, 2, 3, 4, 5, 6, 7, 8, 9].map(n => nearby.createObject(test, { name: "net" + n, signalStrength: 0.3 + n / 100 }))
  Component { id: nearby; FakeNetwork {} }

  readonly property var all: [staff, house, far].concat(others)

  QtObject {
    id: radio
    property string name: "wlp9s0"
    property int type: DeviceType.Wifi
    property bool connected: false
    property bool scannerEnabled: false
    property var networks: ({ values: test.all })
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

  function surface() {
    for (const child of panel.data) if (child.keys !== undefined && child.host !== undefined) return child
    return null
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
  // (net9's, 39 to 40: still two bars, the strongest of the nine).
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
    when(() => panel.rows.length === 12, kept, "the panel lists the networks")
  }

  // Typing an identity while scans come.
  function kept() {
    check(list().interactive, "the list is long enough to scroll")
    panel.joinOrLeave(rowOf("staff"))
    after(100, () => {
      check(identity() !== null && identity().activeFocus, "an enterprise network's prompt: the identity has the keys")
      typeKeys("ana")
      same(identity().text, "ana", "typed")
      const before = identity()
      nudge(others[8])
      after(100, () => {
        check(identity() === before && before.activeFocus, "a scan that changes no bars: the rows not made anew, the keys where they were")
        rescan(far)
        after(100, () => {
          check(identity() !== before, "a row changed: the rows are made anew")
          check(identity().activeFocus && !secret().activeFocus, "and the keys stay in the identity, half typed")
          typeKeys("@uni.it")
          same([identity().text, secret().text], ["ana@uni.it", ""], "where the rest of it goes")
          identity().cursorPosition = 3
          rescan(far)
          after(100, () => {
            typeKeys("x")
            same(identity().text, "anax@uni.it", "at the same place in it")
            upDown()
          })
        })
      })
    })
  }

  // Up and Down between the fields, and no further.
  function upDown() {
    press(Qt.Key_Down)
    check(secret().activeFocus, "Down: the password")
    press(Qt.Key_Down)
    check(secret().activeFocus, "Down again: still the password, never another row")
    press(Qt.Key_Up)
    check(identity().activeFocus, "Up: the identity")
    press(Qt.Key_Up)
    check(identity().activeFocus, "Up again: still the identity")
    same(panel.rows.findIndex(row => row.ssid === "staff"), 0, "the cursor's row as it was")
    gone()
  }

  // The asking network gone from range: no field is left to take Escape.
  function gone() {
    radio.networks = { values: test.all.filter(n => n !== staff) }
    after(100, () => {
      check(identity() === null, "the network gone: its prompt with it, for now")
      press(Qt.Key_Escape)
      radio.networks = { values: test.all }
      after(100, () => {
        same([identity() === null, panel.opened], [true, true], "Escape put the prompt away, the panel still open")
        press(Qt.Key_Escape)
        same(panel.opened, false, "and Escape again closes the panel")
        wifiOff()
      })
    })
  }

  // Wi-Fi turned off with a prompt open.
  function wifiOff() {
    panel.open()
    panel.syncRows()
    panel.joinOrLeave(rowOf("home"))
    check(secret() !== null, "a passphrase's prompt")
    wifiSwitch().toggled()
    same(networking.wifiEnabled, false, "Wi-Fi turned off")
    wifiSwitch().toggled()
    after(100, () => {
      check(secret() === null, "the prompt went with it")
      failed()
    })
  }

  // A failure's two seconds, the rows made anew in the middle of them.
  function failed() {
    panel.joinOrLeave(rowOf("home"))
    secret().insert(0, "hunter22")
    secret().accepted()
    same([house.psks, panel.busy], [1, true], "Enter joins")
    house.connectionFailed(ConnectionFailReason.WifiAuthTimeout)
    same(panel.failure && panel.failure.why, "Wrong password", "a wrong passphrase: said")
    after(1200, () => {
      rescan(far)
      after(1000, () => {
        check(secret() !== null, "the passphrase asked again two seconds after, the rows made anew meanwhile")
        after(100, () => {
          check(secret() !== null && secret().activeFocus, "the passphrase has the keys")
          panel.close()
          finish()
        })
      })
    })
  }
}
