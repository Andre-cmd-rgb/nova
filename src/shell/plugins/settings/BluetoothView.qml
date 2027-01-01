import QtQuick
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Bluetooth: the radio, the devices paired with this computer, and, while
// the page is open, the ones nearby that could be.
Column {
  id: root
  spacing: Style.spacing.huge

  // BlueZ, or a test's stand-in.
  property var bluez: Bluetooth
  readonly property var adapter: bluez.defaultAdapter
  // A radio switched off takes its adapter with it: its switch (rfkill) says
  // that there is one to turn on.
  readonly property bool available: !!adapter || Object.keys(Rfkill.blocked(Rfkill.bluetooth)).length > 0
  readonly property bool powered: !!adapter && adapter.enabled
  readonly property bool blocked: Object.values(Rfkill.switches).some(one => one.type === Rfkill.bluetooth && one.hard)
  readonly property var deviceObjects: bluez.devices ? bluez.devices.values : []

  // Plain values by address, never the devices themselves: BlueZ drops one
  // when a scan forgets it, which would crash the row that holds it. And
  // the addresses as the lists have them, in an order that stays under the
  // pointer.
  property var rows: ({})
  property var mine: []
  property var nearby: []
  // address -> "connect", "pair", "disconnect" or "forget", while it runs;
  // and the last one that did not go: { address, text }
  property var pending: ({})
  property var failure: ({})

  // Settings ends the scan once the page is gone.
  signal discoveryStarted()

  Component.onCompleted: {
    Rfkill.hold()
    sync()
  }
  Component.onDestruction: Rfkill.release()
  onDeviceObjectsChanged: sync()

  // One known only by its address or a service's id says nothing to anybody.
  function named(text) {
    return text !== "" && !/^([0-9a-f]{2}[:-]){5}[0-9a-f]{2}$/i.test(text)
      && !/^([0-9a-f]{8}-([0-9a-f]{4}-){3}[0-9a-f]{12}|[0-9a-f]{32}|0x[0-9a-f]{4,32})$/i.test(text)
  }

  function sync() {
    const now = {}
    for (const device of deviceObjects) {
      const name = device ? String(device.name || device.deviceName || "").trim() : ""
      if (!device || !device.address || !named(name)) continue
      now[device.address] = {
        name: name, connected: !!device.connected, paired: !!(device.paired || device.bonded || device.trusted),
        battery: device.batteryAvailable ? Math.round((device.battery || 0) * 100) : -1
      }
    }
    rows = now
    const sorted = Object.keys(now).sort((a, b) => now[b].connected - now[a].connected || now[a].name.localeCompare(now[b].name))
    mine = inOrder(mine, sorted.filter(one => now[one].connected || now[one].paired))
    nearby = inOrder(nearby, sorted.filter(one => !now[one].connected && !now[one].paired))
  }

  function inOrder(before, now) {
    if (pointer.hovered) now = before.filter(one => now.indexOf(one) >= 0).concat(now.filter(one => before.indexOf(one) < 0))
    return now.join() === before.join() ? before : now
  }
  HoverHandler { id: pointer }

  function act(action, address) {
    if (pending[address]) return
    failure = ({})
    pending = Object.assign({}, pending, { [address]: action })
    jobs.createObject(root, { action: action, address: address }).running = true
  }

  // <said>: what went wrong, and what to do; nothing for a pairing turned
  // down by hand.
  function ended(address, said) {
    const left = Object.assign({}, pending)
    delete left[address]
    pending = left
    if (said.length > 1) failure = { address: address, text: said[0].replace(/ (with|to) .*/, ". ") + said[1] }
    sync()
  }

  Component {
    id: jobs
    Process {
      id: job
      property string action: ""
      property string address: ""
      property var said: []
      // Only the sh ends with the page: a pairing cut off would leave the
      // computer open to others.
      command: ["sh", "-c", '"$@"; exit $?', "sh", "nova-bluetooth-device", "--quiet", action, address]
      stderr: SplitParser { onRead: line => job.said = job.said.concat([line]) }
      onExited: code => root.ended(address, code === 0 ? [] : said)
      onRunningChanged: if (!running) destroy()
    }
  }

  property bool seen: true
  // A device's name, battery and connection change without a word.
  Timer {
    interval: 1500
    repeat: true
    running: root.seen
    onTriggered: root.sync()
  }
  // A scan ends by itself after a while.
  Timer {
    interval: 1000
    repeat: true
    triggeredOnStart: true
    running: root.seen && root.powered && !root.adapter.discovering
    onTriggered: {
      root.discoveryStarted()
      root.adapter.discovering = true
    }
  }

  component Device: ListRow {
    id: entry
    required property string modelData
    readonly property var row: root.rows[modelData] || ({})
    readonly property string busy: root.pending[modelData] || ""
    label: row.name || ""
    detail: ({ connect: "Connecting…", pair: "Pairing…", disconnect: "Disconnecting…", forget: "Forgetting…" })[busy]
      || (row.connected ? "Connected" + (row.battery >= 0 ? ", battery " + row.battery + "%" : "")
        : root.failure.address === modelData ? root.failure.text : "")
    Row {
      spacing: Style.space(8)
      opacity: entry.busy === "" ? 1 : Style.disabledOpacity
      Button {
        visible: entry.row.paired === true
        text: "Forget"
        bordered: true
        tabStop: true
        onClicked: root.act("forget", entry.modelData)
      }
      Button {
        text: entry.row.connected ? "Disconnect" : entry.row.paired ? "Connect" : "Pair"
        bordered: true
        tabStop: true
        onClicked: root.act(entry.row.connected ? "disconnect" : entry.row.paired ? "connect" : "pair", entry.modelData)
      }
    }
  }

  Section {
    Toggle {
      width: parent.width
      label: "Bluetooth"
      detail: BluetoothPower.turning === "on" ? "Turning on…" : BluetoothPower.turning === "off" ? "Turning off…"
        : !root.available ? "It does not answer. Try Restart Bluetooth in the menu."
        : root.blocked ? "Bluetooth is turned off by a switch or a key on this computer." : ""
      enabled: root.available && !root.blocked
      checked: BluetoothPower.on
      onClicked: BluetoothPower.toggle()
    }
  }

  Section {
    title: "MY DEVICES"
    visible: root.powered && root.mine.length > 0
    Repeater {
      model: ScriptModel { values: root.mine }
      Device {}
    }
  }

  Section {
    title: "NEARBY DEVICES"
    visible: root.powered
    Repeater {
      model: ScriptModel { values: root.nearby }
      Device {}
    }
    ListRow {
      visible: root.nearby.length === 0
      label: "Looking for devices…"
      detail: "Put yours in pairing mode: most have a button to hold"
    }
  }
}
