import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../clipboard" as Clipboard
import "../menu" as Menu
import "EmojiSearch.js" as EmojiSearch

// The emoji picker (SUPER + CTRL + E): type to search, the arrows to move,
// Return or a click to put the emoji into the window that had the keys. Those
// used last come first.
Item {
  id: emojis

  property var shell: null
  property var manifest: null
  property bool opened: false

  property var all: []
  property var used: []
  property string query: ""
  property var found: []
  property int cursor: 0

  readonly property int columns: 9

  // The shell's summon and hide.
  function open() {
    // Read at the first opening rather than at login: a few milliseconds.
    if (all.length === 0) {
      all = EmojiSearch.parse(list.text())
      used = EmojiSearch.parseUsed(memory.text())
    }
    opened = true
    search("")
    Qt.callLater(picker.takeKeys)
  }

  function close() {
    opened = false
  }

  // Closed from inside: the shell is told, so that its toggle opens it next.
  function dismiss() {
    opened = false
    if (shell && typeof shell.hide === "function") shell.hide((manifest && manifest.id) || "nova.emojis")
  }

  function search(text) {
    query = text
    found = EmojiSearch.search(all, query, used)
    grid.positionViewAtBeginning()
    moveTo(0)
  }

  function moveTo(index) {
    gate.rowsMoved()
    cursor = found.length > 0 ? Math.max(0, Math.min(index, found.length - 1)) : 0
    picker.look.reveal(grid, cursor)
  }

  function insert(index) {
    const emoji = found[index]
    if (!emoji) return
    dismiss()
    used = EmojiSearch.usedNow(used, emoji)
    memory.setText(JSON.stringify(used) + "\n")
    Quickshell.execDetached(["nova-menu-emoji-insert", emoji, picker.under])
  }

  // Left and Right go round the ends; a row or a page up and down stops there.
  function stepKeys(event) {
    const page = Math.max(1, Math.floor(grid.height / grid.cellHeight))
    const rows = { [Qt.Key_Up]: -1, [Qt.Key_Down]: 1, [Qt.Key_PageUp]: -page, [Qt.Key_PageDown]: page }
    const key = event.key
    if (key === Qt.Key_Left || key === Qt.Key_Backtab) moveTo(Util.stepIndex(cursor, -1, found.length))
    else if (key === Qt.Key_Right || key === Qt.Key_Tab) moveTo(Util.stepIndex(cursor, 1, found.length))
    else if (rows[key]) moveTo(cursor + rows[key] * columns)
    else if (key === Qt.Key_Return || key === Qt.Key_Enter) insert(cursor)
    else return
    event.accepted = true
  }

  PointerMoveGate {
    id: gate
    within: picker.card
  }

  // Made by tools/emoji-list from Unicode's data: Emoji 18.0's emoji-test.txt
  // and CLDR 49's English annotations.
  FileView {
    id: list
    path: Quickshell.env("NOVA_PATH") + "/shell/plugins/emojis/emojis.json"
    preload: false
    blockLoading: true
  }

  FileView {
    id: memory
    path: Commons.Color.stateHome + "/nova/emojis-used.json"
    preload: false
    blockLoading: true
    printErrors: false
  }

  // ---------------------------------------------------------------- the card

  Clipboard.SearchPicker {
    id: picker
    surfaceName: "nova-emojis"
    opened: emojis.opened
    query: emojis.query
    placeholder: "Search emoji"
    // Eight rows, and a peek at the ninth.
    contentHeight: grid.cellHeight * 8 + look.peek
    empty: emojis.found.length === 0
    emptyGlyph: "\u{F0209}"
    emptyText: "No results for “" + emojis.query + "”"

    onSearched: text => emojis.search(text)
    onDismissed: emojis.dismiss()
    onKeyPressed: event => emojis.stepKeys(event)

    // As wide as its columns, whole pixels each, in the middle.
    GridView {
      id: grid
      anchors.horizontalCenter: parent.horizontalCenter
      width: cellWidth * emojis.columns
      height: parent.height
      cellWidth: Math.max(1, Math.floor(parent.width / emojis.columns))
      cellHeight: cellWidth
      model: emojis.found
      // Only the rows in view: each emoji is drawn anew at every opening.
      cacheBuffer: 0
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      Accessible.role: Accessible.List
      Accessible.name: "Emoji"

      delegate: Rectangle {
        id: cell
        required property int index
        required property string modelData
        readonly property bool lit: index === emojis.cursor

        width: grid.cellWidth
        height: grid.cellHeight
        radius: picker.look.radius
        color: lit ? picker.look.cursorPaper : "transparent"

        Accessible.role: Accessible.ListItem
        Accessible.name: modelData
        Accessible.focusable: true
        Accessible.focused: lit
        Accessible.onPressAction: emojis.insert(index)

        Text {
          anchors.centerIn: parent
          textFormat: Text.PlainText
          text: cell.modelData
          // By name: with many fonts there Qt draws a box for an emoji newer
          // than itself. Fontconfig's, so a person's own goes first.
          font.family: "emoji"
          font.pixelSize: Style.font.display
        }

        // The pointer takes the cursor only when it moves itself, not when the
        // grid scrolls under it.
        MouseArea {
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onPositionChanged: mouse => { if (gate.moved(cell, mouse)) emojis.cursor = cell.index }
          onClicked: emojis.insert(cell.index)
        }
      }
    }

    Menu.EdgeFade { flickable: grid; paper: picker.look.paper; atTop: true }
    Menu.EdgeFade { flickable: grid; paper: picker.look.paper }

    // The touchpad scrolls the grid as GTK does.
    TouchpadScroll {
      anchors.fill: grid
      flickable: grid
    }
  }
}
