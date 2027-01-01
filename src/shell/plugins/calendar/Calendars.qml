import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Networking
import Quickshell.Services.UPower
import qs.Commons as Commons
import "Model.js" as Model

// Every calendar: this computer's, the accounts' (iCloud, Google, any CalDAV
// server) and the subscriptions, each a file of its own (Store.qml), listed in
// ~/.config/nova/calendars.json with its name, its colour and whether it is
// shown. nova-calendar-sync writes that list and syncs the files: at login,
// every five minutes (fifteen on battery), when the network comes back, when
// the window opens and a moment after an edit. Never under the lock, nor
// before the boot's first unlock, when the keyring that holds the passwords
// is still locked and would ask for its own behind the lock.
Item {
  id: calendars

  readonly property string configHome: (Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config") + "/nova"
  readonly property string folder: (Quickshell.env("XDG_DATA_HOME") || Quickshell.env("HOME") + "/.local/share") + "/nova/calendar"
  readonly property var localEntry: ({ id: "local", kind: "local", name: "Calendar", color: "accent", shown: true, file: "calendar.ics",
    events: true, tasks: true, readOnly: false })

  property var config: ({ accounts: [], calendars: [] })
  // Every calendar, this computer's first, each with all its fields.
  readonly property var list: {
    var out = [localEntry]
    ;(config.calendars || []).forEach(function (c) {
      if (!c || !c.id || !c.file) return
      if (c.id === "local") out[0] = Object.assign({}, localEntry, c)
      else out.push(Object.assign({ kind: "caldav", color: "accent", shown: true, events: true, tasks: false, readOnly: false }, c))
    })
    return out
  }
  readonly property var accounts: config.accounts || []
  readonly property bool synced: list.some(function (c) { return c.kind !== "local" })
  // How each account's or subscription's last sync went, by its id:
  // { state: ok, offline, signin or error, message, pending }.
  property var status: ({})
  readonly property bool syncing: syncer.running
  property bool googleReady: false

  // ---- the files

  property var stores: ({})
  property int version: 0
  // Changed only when a calendar comes or goes, as the stores are made again
  // for that.
  property var ids: ["local"]
  onListChanged: {
    var next = list.map(function (c) { return c.id })
    if (next.join("\n") !== ids.join("\n")) ids = next
  }

  readonly property var local: stores.local || null
  // The list and every file on it read, or found not to read: what the
  // reminders wait for.
  property bool configRead: false
  readonly property bool loaded: configRead && ids.every(function (id) { return !!stores[id] && (stores[id].loaded || stores[id].unreadable) })
  readonly property bool unreadable: loaded && ids.some(function (id) { return !!stores[id] && stores[id].unreadable })
  readonly property var root: local ? local.root : null
  property string zone: ""

  // The shown calendars' items, for the window, the clock and the reminders.
  readonly property var items: {
    version
    var out = []
    list.forEach(function (c) {
      var s = stores[c.id]
      if (c.shown && s) out = out.concat(s.items)
    })
    return out
  }

  function entry(id) {
    return list.filter(function (c) { return c.id === id })[0] || null
  }

  function storeOf(id) {
    return stores[id || "local"] || null
  }

  function colorOf(id) {
    var c = entry(id)
    return Commons.Color.hue(c ? c.color : "accent")
  }

  // What an account, a subscription or a calendar has to say, or "".
  function stateWords(id) {
    var store = stores[id]
    if (store && store.unreadable) return "Its file cannot be read"
    var s = status ? status[id] : null
    if (!s) return ""
    if (s.state === "signin") return "Sign in again"
    if (s.state === "error") return s.message || "Not synced"
    return [s.state === "offline" ? "Offline" : "", unsent(id)].filter(Boolean).join(", ")
  }

  function unsent(id) {
    var n = status && status[id] ? status[id].pending || 0 : 0
    return n > 0 ? n + (n === 1 ? " change not sent" : " changes not sent") : ""
  }

  function checkGoogle() {
    googleCheck.running = true
  }

  // The calendars an item of <kind> can be put in.
  function choices(kind) {
    return list.filter(function (c) { return !c.readOnly && (kind === "task" ? c.tasks : c.events) })
  }

  function read(text) {
    if (local) local.read(text)
  }

  function readZone() {
    if (zoneReader.running) zoneReader.again = true
    else zoneReader.running = true
  }

  // ---- edits, each in its item's calendar, this computer's when none is said

  function addEvent(fields) {
    var s = storeOf(fields.calendar)
    return s ? s.addEvent(fields) : ""
  }

  function updateEvent(uid, instance, fields, scope, id) {
    var s = storeOf(id)
    return s !== null && s.updateEvent(uid, instance, fields, scope)
  }

  function deleteEvent(uid, instance, scope, id) {
    var s = storeOf(id)
    return s !== null && s.deleteEvent(uid, instance, scope)
  }

  function addTask(fields) {
    var s = storeOf(fields.calendar)
    return s ? s.addTask(fields) : ""
  }

  function updateTask(uid, fields, id) {
    var s = storeOf(id)
    return s !== null && s.updateTask(uid, fields)
  }

  function moveTask(uid, day, id) {
    var s = storeOf(id)
    return s !== null && s.moveTask(uid, day)
  }

  function deleteTask(uid, id) {
    var s = storeOf(id)
    return s !== null && s.deleteTask(uid)
  }

  function moveItem(uid, from, to) {
    var a = storeOf(from), b = storeOf(to)
    return a !== null && b !== null && a !== b && a.moveTo(b, uid)
  }

  // ---- the list: changed here at once, and in its file by nova-calendar-sync

  function setCalendar(id, key, value) {
    var next = JSON.parse(JSON.stringify(config))
    next.calendars = next.calendars || []
    var c = next.calendars.filter(function (x) { return x.id === id })[0]
    if (!c) {
      if (id !== "local") return
      c = Object.assign({}, localEntry)
      next.calendars.unshift(c)
    }
    c[key] = value
    config = next
    setter.ask(["nova-calendar-sync", "set", id, key + "=" + value])
  }

  function remove(id) {
    config = Object.assign({}, config, {
      accounts: accounts.filter(function (a) { return a.id !== id }),
      calendars: (config.calendars || []).filter(function (c) { return c.id !== id && c.account !== id })
    })
    setter.ask(["nova-calendar-sync", "remove", id])
  }

  // ---- syncing

  property bool syncAgain: false
  function sync() {
    if (!synced) return
    rounds.ran()
    if (syncer.running) syncAgain = true
    else syncer.running = true
  }

  // ---- adding an account or a subscription: the calendars it brought, or
  //      what went wrong, in words

  signal added(var result)
  signal failed(string words)
  readonly property bool adding: adder.running

  function addAccount(request) {
    if (adder.running) return
    adder.request = JSON.stringify(request)
    adder.command = ["nova-calendar-sync", request.type === "subscription" ? "subscribe" : "add"]
    adder.running = true
  }

  function cancelAdding() {
    adder.canceled = true
    adder.running = false
  }

  // ---- the processes and files

  Process {
    running: true
    command: ["mkdir", "-p", calendars.folder]
  }

  Instantiator {
    model: calendars.ids
    delegate: Store {
      required property string modelData
      calendar: calendars.entry(modelData) || calendars.localEntry
      zone: calendars.zone
      zones: calendars.zones
      onLackingChanged: zoneTeller.ask()
      onItemsChanged: calendars.version++
      onEdited: if (calendar.kind === "caldav") soon.restart()
      onUnsaved: Quickshell.execDetached(["nova-notification-send", "-u", "critical", "-g", "󰃭", "--app-name", "Calendar", "--",
        "“" + calendar.name + "” could not be saved", "The change is kept until you log out. Free some space on the disk, then change anything to save it."])
    }
    onObjectAdded: function (index, object) { calendars.keep(object.modelData, object) }
    onObjectRemoved: function (index, object) {
      if (calendars.stores[object.modelData] === object) calendars.keep(object.modelData, null)
    }
  }

  function keep(id, store) {
    var next = Object.assign({}, stores)
    if (store) next[id] = store
    else delete next[id]
    stores = next
    version++
  }

  Process {
    id: zoneReader
    property bool again: false
    running: true
    command: ["timedatectl", "show", "-p", "Timezone", "--value"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var name = String(text).trim()
        if (/^[A-Za-z0-9_+\/-]+$/.test(name)) calendars.zone = name
      }
    }
    onExited: {
      if (!again) return
      again = false
      running = true
    }
  }
  Connections {
    target: Commons.Wake
    function onWoke() { calendars.readZone() }
  }

  // The zones files name and do not define, each asked for once.
  property var zones: ({})
  Process {
    id: zoneTeller
    property var asked: []
    function ask() {
      if (running) return
      var names = []
      for (var id in calendars.stores) names = names.concat(calendars.stores[id].lacking)
      names = names.filter(function (n, i) { return asked.indexOf(n) < 0 && names.indexOf(n) === i })
      if (names.length === 0) return
      asked = asked.concat(names)
      command = ["nova-calendar-sync", "zones"].concat(names)
      running = true
    }
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: calendars.zones = Object.assign({}, calendars.zones, Model.readZones(text))
    }
    onExited: ask()
  }

  Commons.WatchedFile {
    path: calendars.configHome + "/calendars.json"
    onLoaded: {
      try {
        var read = JSON.parse(text())
        if (read && Array.isArray(read.calendars)) calendars.config = read
      } catch (e) {
        // Broken by hand: what was read before stays.
      }
      calendars.configRead = true
    }
    onLoadFailed: calendars.configRead = true
  }

  Commons.WatchedFile {
    id: statusFile
    path: Commons.Color.stateHome + "/nova/calendar-sync/status.json"
    onLoaded: {
      try {
        calendars.status = JSON.parse(text()) || {}
      } catch (e) {
        // What was read before stays.
      }
    }
  }

  // A property, so that its running can be read the moment it is set.
  property Process syncer: Process {
    command: ["nova-calendar-sync", "sync"]
    onExited: {
      statusFile.reload()
      if (!calendars.syncAgain) return
      calendars.syncAgain = false
      running = true
    }
  }

  // The lock's service, the battery and the network: properties, as a test
  // has no others to say them with.
  property var lock: null
  property bool onBattery: UPower.onBattery
  property var networking: Networking

  property Commons.Rounds rounds: Commons.Rounds {
    period: (calendars.onBattery ? 15 : 5) * 60000
    wanted: calendars.synced
    lock: calendars.lock
    last: Date.now()
    onDue: calendars.sync()
  }
  Connections {
    target: calendars.networking
    function onConnectivityChanged() {
      if (calendars.networking.connectivity !== NetworkConnectivity.Full) return
      if (calendars.rounds.away) calendars.rounds.missed()
      else calendars.sync()
    }
  }
  property Timer atLogin: Timer {
    interval: 3000
    running: true
    onTriggered: calendars.sync()
  }
  // A moment after an edit, so that a drag and the change after it go together.
  Timer {
    id: soon
    interval: 1500
    onTriggered: calendars.sync()
  }

  // set and remove, one after another, in the order asked.
  Process {
    id: setter
    property var queue: []
    function ask(words) {
      queue = queue.concat([words])
      next()
    }
    function next() {
      if (running || queue.length === 0) return
      command = queue[0]
      queue = queue.slice(1)
      running = true
    }
    onExited: next()
  }

  Process {
    id: adder
    property string request: ""
    property bool canceled: false
    stdinEnabled: true
    onStarted: {
      canceled = false
      write(request + "\n")
      request = ""
    }
    stdout: StdioCollector { id: addedOut; waitForEnd: true }
    stderr: StdioCollector { id: addedErr; waitForEnd: true }
    onExited: function (exitCode) {
      if (canceled) return
      var result = null
      try { result = JSON.parse(addedOut.text) } catch (e) {}
      if (exitCode === 0 && result) {
        calendars.added(result)
        calendars.sync()
      } else {
        calendars.failed(Commons.Util.failureText(addedErr.text, "The account could not be added. Try again."))
      }
    }
  }

  Process {
    id: googleCheck
    command: ["nova-calendar-sync", "google"]
    onExited: function (exitCode) { calendars.googleReady = exitCode === 0 }
  }
}
