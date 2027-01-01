import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui
import "ClipboardHistory.js" as ClipboardHistory
import "../menu" as Menu
import "../../Commons/ClockFormat.js" as ClockFormat

// The clipboard (SUPER + CTRL + V): the 50 newest entries a search finds, and
// the one under the cursor whole beside them. Return pastes it, Shift+Return
// copies it, Alt+Return opens it; Delete takes it out, and Shift+Delete, once
// confirmed, clears it all.
Item {
  id: clipboard

  property var shell: null
  property bool opened: false
  property string query: ""
  property int cursor: 0
  property bool confirmingClear: false

  // The shell's summon, hide and toggle.
  function open() {
    opened = true
    read()
    search("")
    Qt.callLater(picker.takeKeys)
  }

  function close() {
    confirmingClear = false
    opened = false
  }

  // ---------------------------------------------------------------- the rows

  // What the picker shows for each entry (ClipboardHistory.views).
  property var views: []
  property var found: []
  readonly property var chosen: found[cursor] || null

  function read() {
    views = ClipboardHistory.views(history.entries, Date.now(), ClockFormat.twentyFourIn(shell ? shell.shellConfig : null))
  }

  function search(text) {
    query = text
    cursor = 0
    relist()
  }

  // The rows made again, which moves them under the pointer.
  function relist() {
    gate.rowsMoved()
    found = ClipboardHistory.rows(views, query, 50)
    rows.clear()
    for (const view of found)
      rows.append({ kind: view.kind, glyph: glyphs[view.kind], appIcon: view.picture ? Util.fileUrl(view.picture) : "", label: view.label, line: "", mark: "", when: view.when })
    moveTo(cursor)
  }

  readonly property var glyphs: ({ text: "\u{F09A8}", link: "\u{F0339}", file: "\u{F0214}", image: "\u{F02E9}" })

  function moveTo(index) {
    gate.rowsMoved()
    cursor = Math.max(0, Math.min(index, rows.count - 1))
    picker.look.reveal(list, cursor)
  }

  // The pointer takes the cursor only when it moves itself, not when a row
  // slides under it.
  function pointAt(index, row, mouse) {
    if (gate.moved(row, mouse)) cursor = index
  }

  function take(index) {
    cursor = index
    use("paste")
  }

  // ------------------------------------------------------------- the entries

  // The chosen entry pasted, copied or opened, the picker closed. A text goes
  // on the helper's input, as anyone can read a command line.
  function use(how) {
    const view = chosen
    if (!view) return
    const entry = history.entries[view.place]
    close()
    const paste = ["nova-clipboard-paste"].concat(how === "copy" ? ["--copy-only"] : picker.under ? ["--into", picker.under] : [])
    if (view.kind === "image") Quickshell.execDetached(how === "open" ? ["nova-clipboard-open", "image", entry.path] : paste.concat(["image/png", entry.path]))
    else if (how !== "open") helper.give(entry.text, paste.concat(view.files ? ["text/uri-list"] : []))
    else if (view.path) Quickshell.execDetached(["nova-launch", "--", "xdg-open", view.path])
    else helper.give(entry.text, ["nova-clipboard-open", "text", history.textFile(entry)])
  }

  Process {
    id: helper
    property string text: ""

    function give(what, to) {
      text = what
      command = to
      stdinEnabled = true
      running = true
    }

    onStarted: {
      write(text)
      text = ""
      stdinEnabled = false
    }
  }

  function askClear() {
    confirmingClear = history.entries.length > 0
  }

  function keepHistory() {
    confirmingClear = false
    gate.rowsMoved()
    Qt.callLater(picker.takeKeys)
  }

  // The keys the search leaves.
  function rowKeys(event) {
    const steps = { [Qt.Key_Up]: -1, [Qt.Key_Backtab]: -1, [Qt.Key_Down]: 1, [Qt.Key_Tab]: 1, [Qt.Key_PageUp]: -8, [Qt.Key_PageDown]: 8 }
    if (steps[event.key]) moveTo(rows.count > 0 ? Util.stepIndex(cursor, steps[event.key], rows.count) : 0)
    else if (event.key === Qt.Key_Home) moveTo(0)
    else if (event.key === Qt.Key_End) moveTo(rows.count - 1)
    else if (event.key === Qt.Key_Delete && event.modifiers & Qt.ShiftModifier) askClear()
    else if (event.key === Qt.Key_Delete) { if (chosen) history.drop(chosen.place) }
    else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) use(event.modifiers & Qt.AltModifier ? "open" : event.modifiers & Qt.ShiftModifier ? "copy" : "paste")
    else return
    event.accepted = true
  }

  // A copy that comes while it is open, or an entry taken out.
  History {
    id: history
    onEntriesChanged: {
      if (!clipboard.opened) return
      const at = clipboard.cursor
      clipboard.read()
      clipboard.search(clipboard.query)
      clipboard.moveTo(at)
    }
  }

  ListModel { id: rows }

  PointerMoveGate {
    id: gate
    within: picker.card
  }

  // ---------------------------------------------------------------- the card

  SearchPicker {
    id: picker
    readonly property bool bare: history.entries.length === 0
    surfaceName: "nova-clipboard"
    opened: clipboard.opened
    query: clipboard.query
    placeholder: "Search the clipboard"
    cardWidth: bare ? look.width : Style.space(880)
    // Eight rows, and a peek at the ninth.
    contentHeight: bare ? Style.space(140) : look.rowHeight * 8 + look.rowGap * 7 + (history.entries.length > 8 ? look.rowGap + look.peek : 0)
    empty: rows.count === 0
    emptyGlyph: "\u{F014C}"
    emptyText: bare ? "What you copy shows up here" : "No matches for “" + clipboard.query + "”"

    onSearched: text => clipboard.search(text)
    onDismissed: clipboard.close()
    onKeyPressed: event => clipboard.rowKeys(event)

    headerEnd: PanelActionButton {
      visible: !picker.bare
      iconText: "\u{F01B4}"
      tooltipText: "Clear the clipboard (Shift+Delete)"
      foreground: picker.look.quiet
      fontFamily: picker.look.font
      Accessible.role: Accessible.Button
      Accessible.name: "Clear the clipboard"
      onClicked: clipboard.askClear()
    }

    dialog: ConfirmDialog {
      parent: picker.contentItem
      anchors.fill: parent
      z: 1
      asking: clipboard.confirmingClear
      question: "Clear the clipboard and its history?"
      yes: "Clear"
      onKept: clipboard.keepHistory()
      onConfirmed: {
        clipboard.keepHistory()
        history.clear()
      }
    }

    ListView {
      id: list
      width: Math.min(Style.space(360), parent.width / 2)
      height: parent.height
      model: rows
      // As the menu's list (MenuWindow.qml).
      currentIndex: -1
      clip: true
      spacing: picker.look.rowGap
      boundsBehavior: Flickable.StopAtBounds
      Accessible.role: Accessible.List
      Accessible.name: "Clipboard"

      delegate: Menu.MenuRow {
        required property string when
        menu: clipboard
        look: picker.look
        note: when
      }
    }

    // The touchpad scrolls the list as GTK does.
    TouchpadScroll {
      anchors.fill: list
      flickable: list
    }

    Menu.EdgeFade { flickable: list; paper: picker.look.paper; atTop: true }
    Menu.EdgeFade { flickable: list; paper: picker.look.paper }

    // The entry under the cursor, whole.
    Item {
      id: pane
      readonly property string picture: clipboard.chosen ? clipboard.chosen.picture : ""
      anchors { left: list.right; right: parent.right; top: parent.top; bottom: parent.bottom; leftMargin: picker.look.inset * 2 + 1; rightMargin: picker.look.inset }
      visible: rows.count > 0

      Rectangle {
        x: -picker.look.inset - width
        width: Style.spacing.hairline
        height: parent.height
        color: Util.alpha(picker.look.ink, 0.15)
      }

      // A picture's file by its name until the picture is there, or where it
      // is not to be had.
      Text {
        anchors { left: parent.left; right: parent.right; top: parent.top; bottom: keys.top; topMargin: picker.look.inset; bottomMargin: picker.look.inset }
        visible: shown.status !== Image.Ready
        textFormat: Text.PlainText
        text: clipboard.chosen ? clipboard.chosen.whole : ""
        color: picker.look.ink
        font.family: picker.look.font
        font.pixelSize: Style.font.title
        wrapMode: Text.Wrap
        elide: Text.ElideRight
      }

      Image {
        id: shown
        anchors { left: parent.left; right: parent.right; top: parent.top; bottom: keys.top; topMargin: picker.look.inset; bottomMargin: picker.look.inset }
        source: pane.picture ? Pictures.safe(Util.fileUrl(pane.picture), "", { thumb: Math.min(4096, Math.max(width, height) * Screen.devicePixelRatio) }) : ""
        sourceSize: Qt.size(width * Screen.devicePixelRatio, height * Screen.devicePixelRatio)
        fillMode: Image.PreserveAspectFit
        asynchronous: Util.loadsAsync(source)
        Accessible.role: Accessible.Graphic
        Accessible.name: "The picture copied"
      }

      Text {
        id: keys
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom; bottomMargin: picker.look.lineGap }
        textFormat: Text.PlainText
        text: "Return pastes · Shift + Return copies\nAlt + Return opens · Delete removes"
        color: picker.look.quiet
        font.family: picker.look.font
        font.pixelSize: Style.font.bodySmall
        wrapMode: Text.Wrap
      }
    }
  }
}
