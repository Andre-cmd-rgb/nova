import QtQuick
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Io
import Quickshell.Services.Pipewire
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import qs.Ui as Ui
import "Model.js" as Model
import "../network" as Menus
import "../network/Rows.js" as Rows

// Bluetooth on the bar: its icon says off, on, or on with a device connected,
// and a right click turns it on or off, as do b in the menu and
// `nova-shell nova.bluetooth toggleBluetooth`. A click opens the menu: a
// switch, the devices connected, those paired, and those a scan finds while
// it is open. A click on a device connects or disconnects it, one that is not
// paired yet by pairing it: nova-sessiond asks for the code that may need.
//
// Ui.Panel rather than Panel: qmllint takes a bare Panel for this file.
Ui.Panel {
  id: bluetooth
  widgetId: "nova.bluetooth"

  visible: reachable
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // A test's stand-ins, or BlueZ and PipeWire.
  property var bluez: Bluetooth
  property var sound: Pipewire

  // ---- the radio -------------------------------------------------------------

  readonly property var adapter: bluez.defaultAdapter
  readonly property bool live: !!adapter && adapter.enabled
  // Its rfkill switches: off, some computers cut the adapter's power, and the
  // switch alone is left to turn it on again.
  readonly property var switches: Object.values(Rfkill.switches).filter(one => one.type === Rfkill.bluetooth)
  readonly property bool reachable: !!adapter || switches.length > 0
  // For Model.js.
  readonly property var radio: ({
    blocked: switches.some(one => one.hard),
    on: BluetoothPower.asked === null ? live : BluetoothPower.asked,
    turning: BluetoothPower.turning,
    connected: rows.filter(row => row.connected).length
  })

  Component.onCompleted: Rfkill.hold()

  function toggleBluetooth() {
    if (reachable && !radio.blocked) BluetoothPower.toggle()
  }

  // ---- the rows --------------------------------------------------------------

  readonly property var devices: bluez.devices ? bluez.devices.values : []
  readonly property var rows: live ? Model.rows(devices) : []
  // The order they stand in, kept while the user may be about to click one.
  property var places: []
  property bool held: false
  onRowsChanged: Qt.callLater(arrange)
  onHeldChanged: if (!held) Qt.callLater(arrange)

  function arrange() {
    if (opened) places = Rows.arrange(places, rows, held && live)
    else if (!live) places = []
  }

  function rowAt(address) {
    return rows.find(row => row.key === address) || null
  }

  Menus.Cursor {
    id: spot
    stops: (bluetooth.radio.blocked ? [] : ["switch"]).concat(bluetooth.places.map(place => place.key))
    onShownChanged: if (shown) bluetooth.held = true
    onStepped: list.reveal(bluetooth.places.findIndex(place => place.key === at))
  }

  onPlacesChanged: begin()

  // The keys begin on the first row, once there is one.
  function begin() {
    if (!spot.shown) spot.home(places.length > 0 ? places[0].key : "switch")
  }

  onOpenedChanged: {
    if (!opened) return
    held = false
    failure = null
    spot.shown = false
    arrange()
    begin()
  }

  // ---- what is done ----------------------------------------------------------

  // Address: the verb under way. The last failure: { address, why, detail }.
  property var doing: ({})
  property var failure: null

  function act(address, verb) {
    if (doing[address] || !rowAt(address)) return
    failure = null
    doing = Object.assign({}, doing, { [address]: verb })
    jobs.createObject(bluetooth, { command: ["nova-bluetooth-device", "--quiet", verb, address], address: address, verb: verb }).running = true
  }

  function press(address) {
    const row = rowAt(address)
    if (address === "switch") toggleBluetooth()
    else if (row) act(address, row.connected ? "disconnect" : row.paired ? "connect" : "pair")
  }

  function forget(address) {
    const row = rowAt(address)
    if (row && row.paired) act(address, "forget")
  }

  // nova-bluetooth-device's two lines on what went wrong, or none for a
  // pairing the user turned down.
  function ended(address, verb, code, said) {
    const left = Object.assign({}, doing)
    delete left[address]
    doing = left
    if (code === 0 && (verb === "pair" || verb === "connect")) sounded.wait(address)
    if (code === 0 || said.length < 2) return
    if (opened) failure = { address: address, why: verb === "pair" ? "Could not pair" : "Could not connect", detail: said[1] }
    else Quickshell.execDetached(["nova-notification-send", "-u", "normal", "-g", "󰂯", "--", said[0], said[1]])
  }

  Component {
    id: jobs
    Process {
      id: job
      property string address: ""
      property string verb: ""
      property var said: []
      property bool heard: false
      stderr: SplitParser { onRead: line => job.said = job.said.concat([line]) }
      onExited: code => {
        heard = true
        bluetooth.ended(address, verb, code, said)
      }
      // One that could not start only stops running.
      onRunningChanged: if (!running) {
        if (!heard) bluetooth.ended(address, verb, 1, [])
        destroy()
      }
    }
  }

  // ---- sound -----------------------------------------------------------------

  readonly property var nodes: sound.nodes ? sound.nodes.values : []

  // A device that has just connected takes the sound, once PipeWire has an
  // output for it.
  Timer {
    id: sounded
    property string address: ""
    readonly property var sink: address === "" ? null : Model.sinkOf(bluetooth.nodes, address)
    interval: 10000
    function wait(device) {
      address = device
      restart()
    }
    onSinkChanged: if (sink) {
      Quickshell.execDetached(["nova-audio-output-set-default", String(sink.id), sink.name])
      Qt.callLater(() => { address = "" })
    }
    onTriggered: address = ""
  }

  // What the outputs say of themselves comes only while it is asked for.
  PwObjectTracker {
    objects: bluetooth.opened && bluetooth.sound === Pipewire
      ? bluetooth.rows.filter(row => row.connected).map(row => Model.sinkOf(bluetooth.nodes, row.key)).filter(node => node !== null) : []
  }

  // ---- the scan --------------------------------------------------------------

  // The radio looks for devices while the menu is open. A scan left running
  // makes headphones stutter, so the one started here is stopped here: asked
  // each second, as BlueZ turns a start away while the adapter comes up, and
  // Quickshell drops a stop sent before the start has been answered.
  property bool scans: false
  readonly property bool scanning: !!adapter && adapter.discovering === true

  Timer {
    interval: 1000
    repeat: true
    triggeredOnStart: true
    running: bluetooth.opened && bluetooth.live && !bluetooth.scanning
    onTriggered: {
      bluetooth.scans = true
      bluetooth.adapter.discovering = true
    }
  }

  Timer {
    property int tries: 0
    interval: 1000
    repeat: true
    triggeredOnStart: true
    running: !bluetooth.opened && bluetooth.scans && bluetooth.scanning
    onRunningChanged: tries = 0
    onTriggered: {
      // Three, as the scan may be another program's too.
      if (++tries > 3) bluetooth.scans = false
      else bluetooth.adapter.discovering = false
    }
  }

  Component.onDestruction: {
    Rfkill.release()
    if (scans && scanning) adapter.discovering = false
  }

  // ---- the bar ---------------------------------------------------------------

  readonly property string glyph: !reachable ? "" : !live ? "󰂲" : radio.connected > 0 ? "󰂱" : "󰂯"

  BarIcon {
    id: button
    anchors.fill: parent
    bar: bluetooth.bar
    glyph: bluetooth.glyph
    onClicked: which => {
      if (which === Qt.RightButton) bluetooth.toggleBluetooth()
      else bluetooth.toggle()
    }
  }

  // ---- the menu --------------------------------------------------------------

  PanelSurface {
    id: card
    widget: button
    host: bluetooth
    keys: keys
    wantHeight: list.y + list.contentHeight
    tallest: Style.space(560)

    PanelKeys {
      id: keys
      anchors.fill: parent
      panel: bluetooth
      onStepped: (dx, dy) => {
        const row = bluetooth.rowAt(spot.at)
        spot.nudge(dx, dy, !!row && row.paired)
      }
      onActivated: {
        if (!spot.shown) return
        if (spot.aside) bluetooth.forget(spot.at)
        else bluetooth.press(spot.at)
      }
      onErased: if (spot.shown) bluetooth.forget(spot.at)
      onStruck: text => { if (text.toLowerCase() === "b") bluetooth.toggleBluetooth() }

      Column {
        id: head
        anchors { left: parent.left; right: parent.right; top: parent.top }
        spacing: Style.space(12)

        PanelHeader {
          glyph: bluetooth.glyph
          dimmed: !bluetooth.live
          title: "Bluetooth"
          note: Model.note(bluetooth.radio)
          ink: bluetooth.ink

          end: ToggleSwitch {
            id: radioSwitch
            visible: bluetooth.reachable && !bluetooth.radio.blocked
            checked: bluetooth.radio.on
            hasCursor: spot.on("switch")
            foreground: bluetooth.ink
            onHovered: on => { if (on) spot.point("switch") }
            onToggled: bluetooth.toggleBluetooth()
            Accessible.role: Accessible.CheckBox
            Accessible.name: "Bluetooth"
            Accessible.checked: checked

            PanelToolTip {
              visible: radioSwitch.containsMouse
              text: bluetooth.radio.on ? "Turn Bluetooth off" : "Turn Bluetooth on"
            }
          }
        }

        PanelSeparator { visible: empty.visible || bluetooth.places.length > 0 }

        Text {
          id: empty
          visible: text !== ""
          width: parent.width
          textFormat: Text.PlainText
          wrapMode: Text.WordWrap
          text: Model.emptyText(bluetooth.radio, bluetooth.places.length)
          color: Commons.Color.quieter(bluetooth.ink, Commons.Color.popups.background, 0.71)
          font { family: Style.font.family; pixelSize: Style.font.body }
        }
      }

      Menus.MenuList {
        id: list
        anchors { left: parent.left; right: parent.right }
        y: head.height + (bluetooth.places.length > 0 ? Style.space(8) : 0)
        height: Math.max(0, keys.height - y)

        model: ScriptModel { values: bluetooth.places.map(place => place.key) }

        HoverHandler { onHoveredChanged: if (hovered) bluetooth.held = true }

        delegate: Column {
          id: entry
          required property string modelData
          required property int index
          readonly property string heading: Rows.heading(bluetooth.places, index)
          // What it last was, for a device gone while its row stays.
          property var device: ({})
          readonly property var now: bluetooth.rowAt(modelData)
          onNowChanged: if (now) device = now
          Component.onCompleted: if (now) device = now
          readonly property string verb: bluetooth.doing[modelData] || ""
          readonly property var fault: bluetooth.failure && bluetooth.failure.address === modelData ? bluetooth.failure : null

          width: parent ? parent.width : 0
          spacing: Style.space(4)

          PanelSectionHeader {
            visible: entry.heading !== ""
            topPadding: entry.index > 0 ? Style.space(8) : Style.space(2)
            text: entry.heading
            foreground: bluetooth.ink
          }

          Menus.MenuRow {
            width: parent.width
            cursor: spot
            stop: entry.modelData
            ink: bluetooth.ink
            icon: entry.device.icon || ""
            title: entry.device.title || ""
            current: !!entry.now && entry.now.connected
            faint: !entry.now
            failed: !!entry.fault
            status: entry.fault ? entry.fault.why : entry.now ? Model.status(entry.now, entry.verb, Model.quality(Model.sinkOf(bluetooth.nodes, entry.modelData))) : "Out of reach"
            detail: entry.fault ? entry.fault.detail : ""
            action: entry.now && entry.now.paired && entry.verb === "" ? "󰅙" : ""
            actionName: "Forget"
            hint: !entry.now || entry.verb !== "" ? "" : entry.now.connected ? "Disconnect" : entry.now.paired ? "Connect" : "Pair"
            onClicked: bluetooth.press(entry.modelData)
            onActed: bluetooth.forget(entry.modelData)
            onHeightChanged: if (entry.fault) Qt.callLater(list.reveal, entry.index)
          }
        }
      }
    }
  }
}
