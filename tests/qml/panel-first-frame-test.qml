// platform: wayland
import QtQuick
import Quickshell
import Quickshell.Networking
import "lib"
import "plugins/panels/network" as Network
import "plugins/panels/bluetooth" as Bluetooth

// A bar panel's first frame shows what the shell already knows: the network
// and Bluetooth panels, the real Panel.qml files on a fake bar, with
// stand-ins for NetworkManager's radio (12 networks in range, as it has
// them from its last scan) and BlueZ (8 devices, one connected). As each
// panel opens, the first frame its card's window draws (its
// afterAnimating: the items as they are synced to be drawn) is compared
// with the card once it has faded in: as many rows shown, and as tall. A
// row counts when it is drawn inside its list's clip. The network card is
// made at login and kept (Ui/CardLoader.qml's <kept>), so it is there
// before the panel first opens.
//
// The radio lists the networks as Quickshell does (nm/wireless.cpp's
// registerNetwork, 0.3.2): one neither known nor joined only while the
// scanner is on. What is in range stays the same throughout, so the rows
// a card settles with are those of its first frame, at each opening. On
// the P1 the card drew the joined and known networks, and the rest about
// 0.2 s later: the panel turned the scanner on a beat after it opened.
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
      function summon(id, argument) {}
      function updateEntryInline(id, entry) {}
    }
    function listButton(button, on) {}
    function copiesOf(id) { return [] }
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
    signal connectionFailed(int reason)
    function connect() {}
    function connectWithPsk(psk) {}
    function disconnect() {}
    function forget() {}
  }

  component FakeDevice: QtObject {
    property string address: ""
    property string name: ""
    property string deviceName: ""
    property bool connected: false
    property bool paired: true
    property bool bonded: false
    property bool trusted: true
    property int state: 0
    property bool batteryAvailable: false
    property real battery: 0
    property bool pairing: false
    function connect() {}
    function disconnect() {}
    function forget() {}
  }

  Component { id: aNetwork; FakeNetwork {} }
  Component { id: aDevice; FakeDevice {} }

  readonly property var inRange: Array.from({ length: 12 }, (_, i) => aNetwork.createObject(test, {
    name: i === 0 ? "home" : "network " + i, connected: i === 0, known: i < 3, signalStrength: 0.9 - i * 0.05
  }))
  readonly property var paired: Array.from({ length: 8 }, (_, i) => aDevice.createObject(test, {
    address: "00:11:22:33:44:" + (10 + i), name: "device " + i, connected: i === 0
  }))

  QtObject {
    id: radio
    property string name: "wlp0s20f3"
    property int type: DeviceType.Wifi
    property bool connected: true
    property bool scannerEnabled: false
    property ScriptModel networks: ScriptModel {
      values: test.inRange.filter(n => radio.scannerEnabled || n.known || n.connected)
    }
  }

  QtObject {
    id: networking
    property int backend: NetworkBackendType.NetworkManager
    property var devices: ({ values: [radio] })
    property int connectivity: NetworkConnectivity.Full
    property bool wifiEnabled: true
  }

  QtObject {
    id: bluez
    property QtObject defaultAdapter: QtObject {
      property bool enabled: true
      property bool discovering: false
    }
    property QtObject devices: ScriptModel { values: test.paired }
  }

  property var network: Network.Panel { bar: test.fakeBar; networking: networking }
  property var bluetooth: Bluetooth.Panel { bar: test.fakeBar; bluez: bluez }

  Waiter { id: waiter }

  function check(name, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  function all(item, test, into) {
    const below = item.contentItem ? [item.contentItem] : item.children
    for (const child of below) {
      if (test(child)) into.push(child)
      all(child, test, into)
    }
    return into
  }

  // A network's row (NetworkItem) or a device's (DeviceItem).
  function isRow(item) {
    return (item.ssid !== undefined && item.eap !== undefined) || (item.slot !== undefined && item.canForget !== undefined)
  }

  // Whether a ListView's row is one the view has placed: a ListView makes
  // the rows past its end ahead of need, a little between frames, and each
  // is under the list's top, half made and hidden by Qt (culled), until the
  // view places it. A row in no ListView is placed where it is.
  function placed(item) {
    for (let cell = item; cell && cell.parent; cell = cell.parent) {
      const view = cell.parent.parent
      if (!view || typeof view.itemAtIndex !== "function" || cell.parent !== view.contentItem) continue
      for (let i = 0; i < view.count; i++) if (view.itemAtIndex(i) === cell) return true
      return false
    }
    return true
  }

  // Visible, placed, and inside the clip of the list it is in.
  function drawn(card, item) {
    if (!item.visible || item.height <= 0 || !placed(item)) return false
    let clip = null
    for (let up = item.parent; up && !clip; up = up.parent) if (up.clip) clip = up
    if (!clip) return true
    const at = item.mapToItem(card.contentItem, 0, 0).y
    const top = clip.mapToItem(card.contentItem, 0, 0).y
    return at + item.height > top && at < top + clip.height
  }

  function face(card) {
    return all(card, item => item.contentShown !== undefined && item.contentFades !== undefined, [])[0]
  }

  // What the card shows: how many rows it draws, and how tall it is.
  function looks(card) {
    const f = face(card)
    return { rows: all(card, isRow, []).filter(row => drawn(card, row)).length, height: f ? Math.round(f.height) : -1 }
  }

  // The panel watched, what its card's first frame showed, and the item in
  // the card that hears its window's frames.
  property var watched: null
  property var first: null
  property var watcher: null

  function watch() {
    const card = watched ? watched.surfaceItem : null
    if (!card || (watcher && watcher.parent === card.contentItem)) return
    watcher = Qt.createQmlObject('import QtQuick; Item { readonly property var frames: Window.window }', card.contentItem)
  }

  // A card made as its panel opens is watched the moment it is made, before
  // it has drawn.
  Connections {
    target: test.watched
    function onSurfaceItemChanged() { test.watch() }
  }

  Connections {
    target: test.watcher ? test.watcher.frames : null
    function onAfterAnimating() {
      if (!test.first && test.watched?.surfaceItem) test.first = test.looks(test.watched.surfaceItem)
    }
  }

  // Opens <panel>, and goes on to <then> with what its first frame showed
  // and what the card shows once it has faded in.
  function opening(panel, what, then) {
    watched = panel
    first = null
    watch()
    panel.open()
    waiter.when(() => first !== null && face(panel.surfaceItem).opacity === 1, what + ": the card fades in",
      () => then(first, looks(panel.surfaceItem)))
  }

  Component.onCompleted: Qt.callLater(run)

  // Quickshell readies a LazyLoader a turn after it is made, the kept
  // card's as well: in the bar that is long before a click.
  function run() {
    waiter.when(() => network.surfaceItem !== null, "the network card is made at login, before the panel first opens", () => {
      check("the network card is made at login, before the panel first opens", true, true)
      opening(network, "network", networkOpened)
    })
  }

  function networkOpened(firstFrame, settled) {
    check("network: the card shows rows", settled.rows >= 5, true)
    check("network: its first frame shows the rows it settles with, as tall", firstFrame, settled)
    network.close()
    waiter.when(() => !network.surfaceItem || !network.surfaceItem.visible, "network: the card fades out",
      () => opening(network, "network again", networkAgain))
  }

  function networkAgain(firstFrame, settled) {
    check("network, reopened: its first frame shows the rows it settles with, as tall", firstFrame, settled)
    network.close()
    opening(bluetooth, "Bluetooth", bluetoothOpened)
  }

  function bluetoothOpened(firstFrame, settled) {
    check("Bluetooth: the card shows rows", settled.rows >= 8, true)
    check("Bluetooth: its first frame shows the rows it settles with, as tall", firstFrame, settled)
    bluetooth.close()
    console.log("DONE")
    Qt.quit()
  }
}
