import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Notifications
import qs.Commons
import qs.Commons as Commons
import "Notes.js" as Notes

// Nova's notifications: the server on the session bus, the toasts on every
// screen (ToastWindow), and the list of those that went by (History).
//
// A notification is a row (Notes.rowOf), newest first in <rows>. One rule
// says where it is: a toast that leaves the screen, by itself or dismissed,
// goes to the list, and stays open to its sender, so that its buttons work
// there too; it is gone once it is answered, cleared from the list, or closed
// by its sender. What is only passing (Nova's own "Copied") goes with its
// toast.
//
// The rows are kept in Nova's runtime folder, private to the account and gone
// with the session, for a shell that restarts.
Item {
  id: notifications

  // Injected by the shell.
  property var shell: null

  property var rows: []
  readonly property var piles: Notes.piles(rows, replying)
  // What came and was neither seen in the list nor dismissed.
  readonly property int unread: rows.filter(row => row.unread).length
  // Something is in the list, past its time as a toast.
  readonly property bool waiting: rows.some(row => !row.up && !row.passing)

  // The rows as they are now; <rows>, which the windows draw, follows once a
  // turn, however many came in it.
  property var now: []
  // The notification of each row whose sender can still be answered, by key.
  property var live: ({})

  readonly property string folder: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/notifications/"
  readonly property string session: Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") || ""
  readonly property var config: shell && shell.shellConfig && shell.shellConfig.doNotDisturb || ({})

  // ------------------------------------------------------- do not disturb

  readonly property bool doNotDisturb: dnd.on
  property string heldBy: ""

  function setDoNotDisturb(on) {
    dnd.set(!!on)
  }

  readonly property Dnd dnd: Dnd {
    settings: notifications.config
    path: Commons.Color.stateHome + "/nova/notifications.json"
  }

  readonly property Quiet quiet: Quiet {
    locked: notifications.shell ? notifications.shell.serviceFor("nova.lock")?.locked === true : false
    dnd: notifications.dnd.on
    automatic: notifications.config.automatic !== false
    onReasonChanged: {
      if (reason !== "") notifications.heldBy = reason
      else Qt.callLater(notifications.tellMissed)
      if (reason !== "" && reason !== "locked") notifications.hush(reason)
    }
  }

  // What is up as toasts are held back leaves the screen, which others may see
  // now, and what waits for an answer is told again after it. Under the lock
  // all stay, out of sight.
  function hush(why) {
    for (const row of now) {
      if (!row.up || row.key === replying || Notes.comesUp(row, why)) continue
      lower(row.key, false)
      if (row.stays === 0) set(row.key, { missed: true })
    }
  }

  // What was held back, once nothing holds toasts back: the one there is, or
  // how many there are.
  function tellMissed() {
    const missed = now.filter(row => row.missed)
    if (quiet.reason !== "" || missed.length === 0) return
    change(now.map(row => row.missed ? Object.assign({}, row, { missed: false }) : row))
    if (listing) return
    if (missed.length === 1) return raise(missed[0].key)
    const said = Notes.rowOf({
      id: 0, appName: "nova-action", summary: missed.length + " notifications came", body: Notes.WHILE[heldBy],
      hints: { "nova-glyph": "\u{F009A}" }, urgency: Notes.LOW, expireTimeout: 10000, transient: true
    }, { run: null, answers: [] }, null, Date.now())
    said.list = true
    change([said].concat(now.filter(row => !row.list)))
    raise(said.key)
  }

  // ------------------------------------------------------------- the rows

  function at(key) {
    return now.find(row => row.key === key) || null
  }

  function change(next) {
    now = next
    Qt.callLater(publish)
  }

  function set(key, changes) {
    change(now.map(row => row.key === key ? Object.assign({}, row, changes) : row))
  }

  function publish() {
    rows = now
    if (!save.running) save.start()
  }

  // A row gone, and its sender told how: "expired", or dismissed.
  function drop(key, how) {
    const note = live[key]
    delete live[key]
    delete ends[key]
    delete drafts[key]
    if (replying === key) replying = ""
    change(now.filter(row => row.key !== key))
    aim()
    try {
      if (note) how === "expired" ? note.expire() : note.dismiss()
    } catch (e) {
      // Freed by the server already.
    }
  }

  // The desktop entry of a notification's app, or null.
  function appOf(row) {
    if (row.own || row.app === "notify-send" || DesktopEntries.applications.values.length === 0) return null
    return (row.entry ? DesktopEntries.byId(row.entry) : null) || (row.app ? DesktopEntries.heuristicLookup(row.app) : null)
  }

  function nameOf(row) {
    return row.own && row.app === "nova-action" ? "Nova" : appOf(row)?.name || row.app || row.entry.split(".").pop() || "Other"
  }

  // ------------------------------------------------------------- arrivals

  NotificationServer {
    keepOnReload: false
    imageSupported: true
    actionsSupported: true
    inlineReplySupported: true
    bodyMarkupSupported: true
    bodyHyperlinksSupported: true
    persistenceSupported: true
    onNotification: note => notifications.arrive(note)
  }

  // The commands a notification's file gives, read as it comes: its sender
  // removes the file once the server has answered. What changes a
  // notification brings its own file, or takes the commands away: any program
  // may send one under the id of another.
  function commandsOf(note, was) {
    const name = Notes.commandName(note.hints)
    if (name === "") return null
    if (was && was.command === name) return { run: was.run, answers: was.own ? was.answers.filter(answer => answer.argv) : [] }
    reader.path = folder + name
    reader.reload()
    return Notes.commandsOf(reader.text())
  }

  FileView {
    id: reader
    blockAllReads: true
    printErrors: false
  }

  function arrive(note) {
    // Or the server frees it as this returns.
    note.tracked = true
    const row = Notes.rowOf(note, commandsOf(note, null), null, Date.now())
    live[row.key] = note
    note.closed.connect(() => notifications.closed(row.key, note))
    for (const name of ["summary", "body", "appName", "appIcon", "image", "urgency", "expireTimeout", "hints", "actions"])
      note[name + "Changed"].connect(() => notifications.refresh(row.key, note))
    change([row].concat(now))
    place(row)
    for (const old of Notes.over(now.filter(row => row.key !== replying))) drop(old.key, "expired")
  }

  // A row new, or saying something new: up, or to the list.
  function place(row) {
    const held = quiet.reason !== "" && !Notes.comesUp(row, quiet.reason)
    if (held && row.passing) drop(row.key, "expired")
    else if (held || listing) set(row.key, { up: false, unread: !listing, missed: held && !listing })
    else raise(row.key)
  }

  // Its sender changed it in place: one signal a property, each with all of
  // them new already.
  function refresh(key, note) {
    const was = at(key)
    if (!was || live[key] !== note) return
    const row = Notes.rowOf(note, commandsOf(note, was), was, 0)
    if (!Notes.changed(was, row)) return
    Object.assign(row, { up: was.up, unread: was.unread, missed: was.missed })
    if (!Notes.isNews(was, row)) return set(key, row)
    row.time = Date.now()
    change([row].concat(now.filter(other => other.key !== key)))
    place(row)
  }

  function closed(key, note) {
    if (live[key] !== note) return
    delete live[key]
    drop(key, "")
  }

  // ------------------------------------------------------------- the toasts

  // When each toast that leaves by itself does, by key. Every clock stands
  // still while the pointer is on a toast, a reply is being written, or the
  // screen is locked.
  property var ends: ({})
  property real stoodStill: 0
  readonly property bool still: windows.some(window => window?.pointed) || replying !== "" || quiet.locked

  onStillChanged: {
    const moment = Date.now()
    if (still) stoodStill = moment
    else for (const key of Object.keys(ends)) ends[key].at += moment - Math.max(stoodStill, ends[key].from)
    aim()
  }

  function raise(key) {
    const row = at(key)
    if (!row) return
    const moment = Date.now()
    if (row.stays > 0) ends[key] = { from: moment, at: moment + row.stays }
    else delete ends[key]
    set(key, { up: true, unread: !row.passing, missed: false })
    for (const pile of Notes.piles(now, replying).slice(Notes.PILES))
      for (const one of pile.rows) if (one.key !== replying) lower(one.key, false)
    aim()
  }

  // A toast off the screen: to the list, or gone if it only passed by.
  function lower(key, seen) {
    const row = at(key)
    if (!row || !row.up) return
    if (row.passing) return drop(key, seen ? "" : "expired")
    delete ends[key]
    if (replying === key) replying = ""
    set(key, { up: false, unread: row.unread && !seen })
  }

  // None is later than the longest a toast stays: the computer's clock may
  // have been set back.
  function aim() {
    for (const end of Object.values(ends)) end.at = Math.min(end.at, Date.now() + Notes.LONGEST)
    const first = Math.min(...Object.values(ends).map(end => end.at))
    if (still || first === Infinity) return clock.stop()
    clock.interval = Math.max(1, first - Date.now())
    clock.restart()
  }

  Timer {
    id: clock
    onTriggered: {
      const moment = Date.now()
      for (const key of Object.keys(notifications.ends))
        if (notifications.ends[key].at <= moment) notifications.lower(key, false)
      notifications.aim()
    }
  }

  function dismiss(key) {
    lower(key, true)
  }

  function dismissAll() {
    for (const row of now.filter(row => row.up)) lower(row.key, true)
  }

  function newest() {
    return now.find(row => row.up) || null
  }

  // SUPER + comma and SUPER + ALT + comma: false when no toast is up.
  function dismissNewest() {
    const row = newest()
    if (row) dismiss(row.key)
  }

  function invokeNewest() {
    const row = newest()
    if (row) invoke(row.key)
  }

  // -------------------------------------------------------------- answers

  // Does <act>, one of the notification's own, which ends it, unless its
  // sender asked that it stay.
  function answer(key, act) {
    const note = live[key]
    if (!note) return
    const stays = note.resident
    act(note)
    if (stays) lower(key, true)
  }

  // A click: what the notification is for, or its app brought forward. One
  // that asks something waits for its answer.
  function invoke(key) {
    const row = at(key)
    if (!row) return
    const note = live[key]
    const action = note ? Array.prototype.find.call(note.actions, one => one.identifier === "default") : null
    if (row.list) {
      drop(key, "")
      showHistory()
    } else if (row.run) {
      Util.execArgv(row.run)
      drop(key, "")
      leave()
    } else if (action) {
      answer(key, () => action.invoke())
      leave()
    } else {
      if (!row.own) bringForward(row)
      if (row.answers.length === 0 && row.reply === null) drop(key, "")
    }
  }

  // Its button <which>.
  function press(key, which) {
    const row = at(key)
    const button = row ? row.answers[which] : null
    if (!button) return
    if (button.argv) {
      Util.execArgv(button.argv)
      drop(key, "")
      leave()
    } else answer(key, note => Array.prototype.find.call(note.actions, one => one.identifier === button.id)?.invoke())
  }

  function bringForward(row) {
    const names = [row.entry, row.app].filter(name => name !== "" && name !== "notify-send")
    if (names.length === 0) return
    // The command takes a pattern.
    Quickshell.execDetached(["bash", "-c", 'for name; do nova-hyprland-focus-app "$name" && exit; done', "bash"].concat(names.map(name => name.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"))))
    leave()
  }

  // The notification being replied to, and the window the field is in: a
  // screen's name, or "list". What was written and not sent is kept, by key,
  // for when it is taken up again.
  property string replying: ""
  property string replyIn: ""
  property var drafts: ({})

  function startReply(key, where) {
    replyIn = where
    replying = key
  }

  // Its screen gone, a reply goes on where there is one.
  onWindowsChanged: {
    if (replying !== "" && replyIn !== "list" && windows.length > 0 && !windows.some(window => window.where === replyIn)) replyIn = windows[0].where
  }

  function reply(key, text) {
    replying = ""
    delete drafts[key]
    if (text.trim() !== "") answer(key, note => note.sendInlineReply(text))
  }

  // A link in a notification, opened by the app that opens such links.
  function openLink(address) {
    Quickshell.execDetached(["xdg-open", address])
    leave()
  }

  // ------------------------------------------------------------- the list

  readonly property var list: history.item
  readonly property bool listing: !!list && list.open

  // The list has the keyboard for as long as it is open. What was opened from
  // it is to have it.
  function leave() {
    if (listing) list.close()
  }

  // Opens the list, or closes it.
  function showHistory() {
    if (listing) return list.close()
    for (const row of now) if (row.up) lower(row.key, true)
    change(now.map(row => row.unread || row.missed ? Object.assign({}, row, { unread: false, missed: false }) : row))
    // It opens on the newest there is.
    publish()
    history.active = true
    history.item.show()
  }

  function clear(rows) {
    for (const row of rows) drop(row.key, "")
  }

  // Made as it opens, gone once it has faded.
  LazyLoader {
    id: history
    History {
      service: notifications
      onVisibleChanged: if (!visible) Qt.callLater(() => { if (!notifications.listing) history.active = false })
    }
  }

  // ------------------------------------------------------------ restarting

  Timer {
    id: save
    interval: 500
    onTriggered: file.setText(Notes.written(notifications.now, notifications.ends, notifications.session))
  }

  FileView {
    id: file
    path: notifications.folder + "rows.json"
    printErrors: false

    property bool read: false
    onLoaded: {
      if (read) return
      read = true
      const back = Notes.readBack(text(), notifications.session)
      const moment = Date.now()
      notifications.change(notifications.now.concat(back.rows.filter(row => !notifications.at(row.key)).map(row => {
        const end = back.ends[row.key]
        const up = row.up && (row.stays === 0 || !!end && end.at > moment)
        // Long enough to be seen, where little was left.
        if (up && row.stays > 0) notifications.ends[row.key] = { from: moment, at: Math.max(end.at, moment + 3000) }
        return Object.assign(row, { up: up })
      })))
      notifications.aim()
    }
    onLoadFailed: read = true
  }

  IpcHandler {
    target: "notifications"

    function toggleDnd(): string {
      notifications.setDoNotDisturb(!notifications.doNotDisturb)
      return notifications.doNotDisturb ? "on" : "off"
    }

    function showHistory(): string {
      notifications.showHistory()
      return "ok"
    }

    function dismissAll(): string {
      notifications.dismissAll()
      return "ok"
    }
  }

  readonly property var windows: screens.instances

  Variants {
    id: screens
    model: Quickshell.screens

    ToastWindow {
      required property var modelData
      screen: modelData
      where: modelData.name
      service: notifications
    }
  }
}
