// platform: wayland
// stub: bin/rfkill rfkill
// stub: bin/nova-bluetooth-power record
// stub: bin/nova-bluetooth-device ../network-stubs/nova-bluetooth-device
import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/panels/bluetooth"
import "plugins/panels/bluetooth/Model.js" as Model
import qs.Commons as Commons

// The Bluetooth menu, the real Panel.qml on a made-up bar, with made-up
// devices for BlueZ's and key presses and clicks (QtTest's) to its window:
// what it lists and that its rows stay put, pairing that is refused, sound
// going to headphones that connect, the scan, and the radio off, by hand or by
// a switch of the computer's. A picture of each goes to CI's artifacts.
ShellRoot {
  id: test

  component FakeDevice: QtObject {
    property string address: ""
    property string deviceName: ""
    property string name: deviceName
    property string icon: ""
    property bool connected: false
    property bool paired: false
    property bool bonded: false
    property bool trusted: false
    property bool pairing: false
    property int state: connected ? 1 : 0
    property bool batteryAvailable: false
    property real battery: 0
  }

  FakeDevice { id: headphones; address: "AA:BB:CC:00:00:01"; deviceName: "WH-1000XM5"; icon: "audio-headphones"; paired: true; connected: true; batteryAvailable: true; battery: 0.8 }
  FakeDevice { id: speaker; address: "AA:BB:CC:00:00:02"; deviceName: "Kitchen speaker"; icon: "audio-card"; paired: true }
  FakeDevice { id: mouse; address: "AA:BB:CC:00:00:03"; deviceName: "MX Master 3"; icon: "input-mouse"; paired: true }
  FakeDevice { id: keyboard; address: "AA:BB:CC:00:00:04"; deviceName: "Keyboard K380"; icon: "input-keyboard" }
  FakeDevice { id: unnamed; address: "AA:BB:CC:00:00:05"; deviceName: "AA-BB-CC-00-00-05" }
  FakeDevice { id: late; address: "AA:BB:CC:00:00:06"; deviceName: "A phone just switched on"; icon: "phone" }

  QtObject {
    id: radio
    property bool enabled: true
    property bool discovering: false
  }

  QtObject {
    id: stack
    property var defaultAdapter: null
    property var devices: ({ values: [keyboard, unnamed, mouse, speaker, headphones] })
  }

  function output(id, address, codec) {
    return { id: id, name: "bluez_output." + address.replace(/:/g, "_") + ".1", isSink: true, isStream: false, ready: true, properties: { "api.bluez5.codec": codec, "api.bluez5.profile": "a2dp-sink" } }
  }

  QtObject {
    id: pipewire
    property var nodes: ({ values: [test.output(40, headphones.address, "ldac")] })
    property var preferredDefaultAudioSink: null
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

  property Item stage: Item {}
  property Panel panel: Panel { parent: test.stage; bar: test.fakeBar; bluez: stack; sound: pipewire }

  function check(what, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + what + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  property var card: null
  function findCard() { card = Array.from(panel.data).find(child => child.keys !== undefined && child.host !== undefined) }

  // Every shown item under <item> for which <wanted> holds.
  function all(wanted, item) {
    let found = []
    for (const child of (item || card.contentItem).children) {
      if (!child.visible) continue
      if (wanted(child)) found.push(child)
      found = found.concat(all(wanted, child))
    }
    return found
  }

  function rows() { return all(item => item.place !== undefined && item.title !== undefined) }
  function row(title) { return rows().find(one => one.title === title) || null }
  function titles() { return rows().map(one => one.title) }
  function sections() { return all(item => item.reading !== undefined && item.title !== undefined).map(one => one.title) }
  function says(text) { return all(item => item.text === text).length > 0 }
  function header() { return all(item => item.note !== undefined && item.title !== undefined && item.glyph !== undefined)[0] }
  function tips() { return Array.from(panel.children).map(child => child.tip).filter(tip => tip !== undefined) }
  function switches() { return all(item => item.checked !== undefined && item.pressable === true) }

  FileView {
    id: calls
    path: Quickshell.env("HOME") + "/stub-calls"
    blockAllReads: true
    printErrors: false
  }

  // Whether a stub was called so.
  function called(line) {
    calls.reload()
    return calls.text().split("\n").includes(line)
  }

  FileView {
    id: events
    path: Quickshell.env("HOME") + "/rfkill-event"
    blockWrites: true
    printErrors: false
  }

  // QtTest's presses and clicks, to the menu's window.
  TestCase {
    id: input
    name: "input"
    when: false
  }

  function choose(title) { input.mouseClick(row(title), 100, 10) }
  // The pointer off the menu.
  function away() { input.mouseMove(card.contentItem, 1200, 700) }

  Waiter { id: waiter; seconds: 10 }

  function when(ready, what, then) { waiter.when(ready, what, then) }

  // A picture of the screen, once the card has settled.
  Process {
    id: camera
    property var then: null
    onExited: then()
  }

  function picture(name, then) {
    camera.then = then
    camera.command = ["sh", "-c", "mkdir -p /tmp/nova-shots/panels-network; sleep 0.3; grim \"/tmp/nova-shots/panels-network/$1.png\" || true", "sh", "bluetooth-" + name]
    camera.running = true
  }

  property var steps: [none, finds, opens, stays, refused, connects, forgets, names, closes, off, blocked, missed, light, large]
  function go() {
    const step = steps.shift()
    if (step) return step()
    console.log("DONE")
    Qt.quit()
  }

  Component.onCompleted: Qt.callLater(() => {
    findCard()
    go()
  })

  function none() {
    const around = Array.from({ length: 20 }, (_, i) => ({ address: "AA:BB:CC:00:01:" + (10 + i), name: "Device " + (37 * i % 20) }))
    check("new devices stand in the order they were found", Model.rows(around).map(one => one.title), around.map(one => one.name))
    check("with no adapter it is not on the bar", panel.visible, false)
    panel.open()
    when(() => says("This computer has no Bluetooth."), "its menu, opened all the same, says why", () => {
      check("with no switch that would do nothing", switches().length, 0)
      panel.close()
      stack.defaultAdapter = radio
      check("with one it is", panel.visible, true)
      go()
    })
  }

  // With the pointer on the menu already, as a scan takes a while.
  function finds() {
    const all = stack.devices
    stack.devices = { values: [mouse] }
    panel.open()
    input.parent = card.contentItem
    when(() => row("MX Master 3") !== null, "a device paired before is there at once", () => {
      input.mouseMove(row("MX Master 3"), 100, 10)
      input.mouseMove(row("MX Master 3"), 104, 10)
      stack.devices = { values: [mouse, keyboard] }
      when(() => row("Keyboard K380") !== null, "a new one is found", () => {
        check("and is not among those paired", sections(), ["PAIRED", "AVAILABLE"])
        away()
        panel.close()
        stack.devices = all
        go()
      })
    })
  }

  readonly property var first: ["WH-1000XM5", "Kitchen speaker", "MX Master 3", "Keyboard K380"]

  function opens() {
    panel.open()
    when(() => titles().length === first.length, "the rows are there", () => {
      check("those connected, those paired, those around; none without a name", titles(), first)
      check("headphones say their battery and how their sound is sent", row("WH-1000XM5").status, "80% · LDAC")
      check("the header counts, the bar names", [header().note, tips()], ["1 connected", ["WH-1000XM5 80%"]])
      check("a scan runs", radio.discovering, true)
      const begins = words => all(item => item.text === words)[0].mapToItem(null, 0, 0).x
      check("the header's words begin where the rows' do", begins("Bluetooth"), begins("WH-1000XM5"))
      picture("open", go)
    })
  }

  function stays() {
    // The first event only says where the pointer is.
    input.mouseMove(row("MX Master 3"), 100, 10)
    input.mouseMove(row("MX Master 3"), 104, 10)
    const at = row("MX Master 3").mapToItem(null, 0, 0).y
    stack.devices = { values: [late, mouse, speaker, headphones] }
    speaker.connected = true
    when(() => row(late.deviceName) !== null, "a device is found", () => {
      check("no row moved", [titles(), row("MX Master 3").mapToItem(null, 0, 0).y], [first.concat([late.deviceName]), at])
      check("each says what it is now", [row("Kitchen speaker").status, row("Keyboard K380").status], ["Connected", "Out of reach"])
      speaker.connected = false
      stack.devices = { values: [late, keyboard, mouse, speaker, headphones] }
      when(() => row("Keyboard K380").status === "", "it is back", go)
    })
  }

  function refused() {
    choose("Keyboard K380")
    check("a click on a new device pairs it", row("Keyboard K380").status, "Pairing…")
    when(() => row("Keyboard K380").failed, "one that refuses says so", () => {
      check("and what to do", [row("Keyboard K380").status, row("Keyboard K380").detail], ["Could not pair", "Put it in pairing mode and try again."])
      check("its pairing was asked for", called("nova-bluetooth-device --quiet pair AA:BB:CC:00:00:04"), true)
      picture("refused", () => {
        choose(late.deviceName)
        when(() => row(late.deviceName).failed, "one that pairs and does not connect says so", () => {
          check("and not that it did not pair", [row(late.deviceName).status, row(late.deviceName).detail], ["Could not connect", "It is paired: try again once it is on and near."])
          go()
        })
      })
    })
  }

  function connects() {
    choose("Kitchen speaker")
    when(() => called("nova-bluetooth-device --quiet connect AA:BB:CC:00:00:02"), "a click on a paired device connects it", () => {
      check("what failed before is no longer said", row("Keyboard K380").failed, false)
      speaker.connected = true
      when(() => row("Kitchen speaker").status === "Connected", "it is connected", () => {
        pipewire.nodes = { values: [output(40, headphones.address, "ldac"), output(41, speaker.address, "sbc")] }
        when(() => pipewire.preferredDefaultAudioSink?.id === 41, "the sound goes to it", go)
      })
    })
  }

  // The keys: to a row, onto its button, which forgets.
  function forgets() {
    away()
    panel.close()
    panel.open()
    when(() => titles()[0] === "Kitchen speaker", "opened again, the rows are in order", () => {
      input.keyClick(Qt.Key_Down)
      input.keyClick(Qt.Key_Right)
      input.keyClick(Qt.Key_Return)
      when(() => called("nova-bluetooth-device --quiet forget AA:BB:CC:00:00:02"), "the button forgets the device", go)
    })
  }

  function names() {
    headphones.name = "Ana's headphones"
    unnamed.paired = true
    stack.devices = { values: stack.devices.values.concat([unnamed]) }
    late.deviceName = "A phone\njust switched on"
    when(() => row("Ana's headphones") !== null, "a device the user named has that name", () => {
      check("one that is paired is there without a name", row("AA-BB-CC-00-00-05") !== null, true)
      check("a name is on one line", row("A phone just switched on") !== null, true)
      go()
    })
  }

  function closes() {
    when(() => radio.discovering, "the scan runs", () => {
      input.keyClick(Qt.Key_Escape)
      check("Escape closes the menu", panel.opened, false)
      when(() => !radio.discovering, "and the scan ends", () => {
        radio.discovering = true
        waiter.stays(() => radio.discovering, "one that Settings starts then is let be", () => {
          radio.discovering = false
          go()
        })
      })
    })
  }

  function off() {
    radio.enabled = false
    panel.open()
    when(() => says("Turn on Bluetooth to see your devices."), "off, it says what to do", () => {
      check("and lists nothing", [header().note, titles()], ["Turned off", []])
      picture("off", () => {
        input.keyClick(Qt.Key_B)
        check("b turns it on", header().note, "Turning on…")
        when(() => called("nova-bluetooth-power on"), "as asked", go)
      })
    })
  }

  FileView {
    id: latte
    path: Quickshell.env("TEST_PLUGINS") + "/../../themes/catppuccin-latte/colors.toml"
    blockLoading: true
  }

  // With all there is to say: a battery, a failure, a long name.
  function looks(name, then) {
    events.setText("idx 0 type 2 op 0 soft 0 hard 0\n")
    radio.enabled = true
    late.deviceName = "A phone with a very long name of its owner's"
    panel.close()
    panel.open()
    when(() => row("Keyboard K380") !== null && switches().length === 1, "the rows are there, " + name, () => {
      card.reveal(row("Keyboard K380"))
      choose("Keyboard K380")
      when(() => row("Keyboard K380").failed, "one fails, " + name, () => picture(name, then))
    })
  }

  function light() {
    Commons.Color.loadColors(latte.text())
    looks("light", go)
  }

  function large() {
    Commons.Color.shellValues = Object.assign({}, Commons.Color.shellValues, { "font.base-size": "24" })
    looks("large", go)
  }

  function blocked() {
    events.setText("idx 0 type 2 op 0 soft 0 hard 1\n")
    when(() => says("Bluetooth is turned off by a switch or a key on this computer."), "held off by the computer, it says so", () => {
      check("with no switch that would do nothing", switches().length, 0)
      picture("blocked", go)
    })
  }

  // An adapter plugged in after the login, which Quickshell does not see.
  function missed() {
    events.setText("idx 0 type 2 op 0 soft 0 hard 0\n")
    stack.defaultAdapter = null
    when(() => says("Bluetooth started after Nova did. Log in again to use it."), "one that came after the login is said to", () => {
      check("with no switch that would do nothing", switches().length, 0)
      picture("missed", () => {
        stack.defaultAdapter = radio
        go()
      })
    })
  }
}
