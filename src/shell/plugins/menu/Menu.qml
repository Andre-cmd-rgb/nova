import QtQuick
import Quickshell
import Quickshell.Hyprland
import qs.Commons
import qs.Ui
import "MenuModel.js" as MenuModel

// Nova's menu: apps, settings, files and commands on a card over the screen,
// walked with the keys or the pointer and searched by typing, with the answer
// to a sum; and nova-menu-select's chooser, a list to pick from. The shell
// keeps it loaded, calls open() and close(), and reads opened.
Item {
  id: plugin

  // Set by the shell once the plugin has loaded.
  property var shell: null
  // The installed apps (MenuApps.qml).
  readonly property var apps: shell ? shell.appLibrary : null

  // ------------------------------------------------------------------ state

  property bool opened: false
  readonly property bool ready: source.ready
  // Something typed is still being looked for, and may be all there is.
  readonly property bool waiting: source.calculating || source.seeking || source.unread
  readonly property bool reading: source.reading
  // Return came too soon: "first" takes the first row once it is sure what
  // that is, "answer" the answer to the sum typed.
  property string awaited: ""
  property bool choosing: false
  property var chooser: ({ prompt: "", options: [], lined: false, width: 0, maxHeight: 0 })
  // The menu shown, and those walked through to it, for Back.
  property string here: "root"
  property var walked: []
  property string typed: ""
  // The row the keys act on, and the rows (MenuModel.listRow).
  property int cursor: 0
  property var rows: []
  // The app the uninstall question is about, { id, label }, or null.
  property var asking: null

  readonly property string title: {
    if (choosing) return chooser.prompt
    const shown = source.catalog.items.get(here)
    return here === "root" || !shown ? "Search" : shown.title || shown.label
  }

  onOpenedChanged: if (!opened) {
    asking = null
    awaited = ""
    typed = ""
  }

  // ---------------------------------------------------------------- opening

  // {"menu": route} opens the menu at an id or an alias, or runs the command
  // that is; {"mode": "select", ...} the chooser.
  function open(payload) {
    let asked = {}
    try {
      asked = JSON.parse(payload || "{}")
    } catch (notJson) { }
    if (asked.mode === "select") return showChooser(asked)
    const item = source.catalog.items.get(MenuModel.resolve(source.catalog, asked.menu || "root"))
    if (item && item.kind === "action") {
      close()
      run(item)
    } else {
      show(item ? item.id : "root", false)
    }
  }

  function showChooser(asked) {
    const options = Array.isArray(asked.options) ? asked.options : []
    chooser = {
      prompt: String(asked.prompt || "Select"), options: options, lined: options.some(option => String(option).split("\t").length > 2),
      width: Number(asked.width) || 0, maxHeight: Number(asked.maxHeight) || 0
    }
    show("root", true, String(asked.reply || ""))
  }

  // A chooser still waiting when something else is opened is answered as
  // cancelled.
  function show(id, chooses, reply) {
    request.begin(reply || "")
    choosing = chooses
    asking = null
    walked = []
    window.unpin()
    if (!choosing) source.askGuards()
    enter(id)
    opened = true
    Qt.callLater(window.takeKeys)
  }

  // Closes; the chooser's caller is given <pick>, or nothing.
  function close(pick) {
    request.finish(pick || "")
    opened = false
  }

  // ------------------------------------------------------------- the rows

  // The chooser's options, what a search finds, or the menu shown. With
  // <stay>, for rows that came by themselves, the cursor stays on its row:
  // Return does what was lit. But the answer to a sum takes it from the top
  // row, as Return after a sum is meant for its answer.
  function relist(stay) {
    const lit = stay && rows[cursor] && cursor > 0 ? rows[cursor].key : ""
    if (choosing) {
      rows = MenuModel.choiceRows(chooser.options, typed)
    } else if (!typed.trim()) {
      rows = MenuModel.menuRows(source.catalog, here, source.answers)
    } else {
      const finds = MenuModel.searchRows(source.catalog, here, typed, source.answers, source.memory, here === "root" ? source.windows() : [])
      rows = here !== "root" ? finds : MenuModel.answerRows(source.answerFor(typed), typed)
        .concat(MenuModel.timerRows(typed), finds, MenuModel.fileRows(source.files, typed, Quickshell.env("HOME")))
      if (here === "root" && rows.length === 0 && !waiting && !source.isSum) rows = [MenuModel.storeRow(typed)]
    }
    window.show(rows)
    const still = lit ? rows.findIndex(row => row.key === lit) : -1
    cursor = still >= 0 ? still : Math.max(0, Math.min(cursor, rows.length - 1))
    Qt.callLater(window.reveal)
  }

  Connections {
    target: source
    function onUpdated() {
      if (!plugin.opened) {
        // The first opening finds its rows there.
        if (source.ready && plugin.rows.length === 0) plugin.relist()
        return
      }
      if (!source.catalog.items.has(plugin.here)) plugin.here = "root"
      plugin.relist(true)
      plugin.takeAwaited()
    }
  }

  // What Return was pressed for, now that more is known. A file or an answer
  // may still be another until all is; and it was not for the App Center.
  function takeAwaited() {
    const kind = rows.length > 0 ? rows[0].kind : ""
    const late = kind === "" || kind === "file" || kind === "answer"
    if (!awaited || (late && waiting)) return
    const wanted = awaited === "answer" ? kind === "answer" : kind !== "" && rows[0].key !== "store-search"
    awaited = ""
    if (wanted) take(0)
  }

  // ------------------------------------------------------------ moving about

  // <step> rows on: one at a time wraps round the ends, a page stops there.
  function move(step) {
    if (rows.length === 0) return
    gate.rowsMoved()
    cursor = Util.stepIndex(cursor, step, rows.length)
    window.reveal()
  }

  // What is typed is now <text>.
  function filter(text, byPointer) {
    typed = text
    awaited = ""
    cursor = 0
    gate.rowsMoved(byPointer)
    source.search(!choosing && here === "root" ? typed : "")
    relist()
  }

  // Into the menu <id>, with nothing typed.
  function enter(id, byPointer) {
    here = source.catalog.items.has(id) ? id : "root"
    if (here === "power") PowerModes.refresh()
    filter("", byPointer)
  }

  // Back to the menu before, or up from one a route opened.
  function back() {
    if (here === "root") return
    window.pin()
    const before = walked.length > 0 ? walked[walked.length - 1] : source.catalog.items.get(here).parent
    walked = walked.slice(0, -1)
    enter(before)
  }

  // Does what the row at <index> is for.
  function take(index, byPointer) {
    const row = rows[index]
    if (asking) return
    if (!row || (row.kind === "answer" && source.calculating)) {
      if (waiting && typed.trim()) awaited = row ? "answer" : "first"
      return
    }
    if (row.kind === "choice") return close(row.item.pick)
    if (source.catalog.items.has(row.key)) source.learn(typed, row.key)
    if (row.kind === "menu") {
      window.pin()
      walked = walked.concat([here])
      enter(row.key, byPointer)
    } else {
      close()
      run(row.item)
    }
  }

  function run(item) {
    if (item.kind === "app") apps.launch(item)
    else if (item.kind === "window") Hyprland.dispatch("hl.dsp.focus({ window = \"address:0x" + item.address + "\" })")
    else if (item.mode) PowerModes.set(item.mode)
    else if (item.run) Quickshell.execDetached(item.run)
    else Util.execDetached(item.command)
  }

  // Ctrl+Return: a sum goes on in the Calculator, a file is shown in its
  // folder.
  function takeOther(index) {
    const row = rows[index]
    if (asking || !row || (row.kind !== "answer" && row.kind !== "file")) return
    const sum = typed
    close()
    if (row.kind === "file") {
      Quickshell.execDetached(["gdbus", "call", "--session", "--dest", "org.freedesktop.FileManager1",
        "--object-path", "/org/freedesktop/FileManager1", "--method", "org.freedesktop.FileManager1.ShowItems",
        JSON.stringify([Util.fileUrl(row.item.path)]), ""])
    } else if (shell) {
      shell.summon("nova.calculator", JSON.stringify({ expression: sum }))
    }
  }

  // ------------------------------------------------------------- uninstall

  function askUninstall() {
    const row = rows[cursor]
    if (row && row.kind === "app" && apps.removable(row.key.slice("apps.".length))) asking = { id: row.key.slice("apps.".length), label: row.label }
  }

  function keep() {
    asking = null
    gate.rowsMoved()
    Qt.callLater(window.takeKeys)
  }

  function uninstall() {
    const app = asking
    close()
    if (app) apps.remove(app.id, app.label)
  }

  // ------------------------------------------------------------------ keys

  readonly property var steps: new Map([[Qt.Key_Up, -1], [Qt.Key_Backtab, -1], [Qt.Key_Down, 1], [Qt.Key_Tab, 1], [Qt.Key_PageUp, -6], [Qt.Key_PageDown, 6]])

  // True for a key the menu took; the rest are the field's, as are all that
  // edit while its caret is not at the end. Return held down does one thing:
  // it would answer "Shut down the computer?" too.
  function press(event) {
    const key = event.key
    const enter = key === Qt.Key_Return || key === Qt.Key_Enter
    if (enter && event.isAutoRepeat) return true
    if (asking) window.question.key(event)
    else if (key === Qt.Key_Escape) typed ? edit("") : close()
    else if (steps.has(key)) move(steps.get(key))
    else if (enter) event.modifiers & Qt.ControlModifier ? takeOther(cursor) : take(cursor)
    else if (!window.search.atEnd) return false
    else if (key === Qt.Key_Delete) askUninstall()
    else if (Util.editsFilter(event, typed)) edit(Util.editedFilter(event, typed))
    else if ((key === Qt.Key_Backspace || key === Qt.Key_Left) && !typed) back()
    else if (key === Qt.Key_Right && rows[cursor] && rows[cursor].kind === "menu") take(cursor)
    else if (isText(event)) edit(typed + event.text)
    else return false
    return true
  }

  function edit(text) {
    window.pin()
    filter(text)
  }

  // A key that types its character, from the keyboard or its keypad.
  function isText(event) {
    const code = event.text.length > 0 ? event.text.charCodeAt(0) : 0
    return code >= 32 && code !== 127 && (event.modifiers & ~(Qt.ShiftModifier | Qt.KeypadModifier | Qt.GroupSwitchModifier)) === 0
  }

  // Rows slide under a pointer that stands still; only a real move takes the
  // cursor.
  function pointAt(index, row, mouse) {
    if (gate.moved(row, mouse)) cursor = index
  }

  // ------------------------------------------------------------- the parts

  MenuSource {
    id: source
    apps: plugin.apps
    shell: plugin.shell
    open: plugin.opened
  }

  ChooserRequest { id: request }

  PointerMoveGate {
    id: gate
    within: window.card
  }

  MenuWindow {
    id: window
    menu: plugin
  }
}
