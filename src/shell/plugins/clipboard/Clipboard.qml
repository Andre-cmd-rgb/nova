import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "ClipboardHistory.js" as ClipboardHistory
import "../../Commons/ClockFormat.js" as ClockFormat

// The clipboard (SUPER + CTRL + V): the history's 50 newest entries a
// search finds, a line each, and the one under the cursor whole beside
// them. Return pastes it, Shift+Return copies it, Alt+Return opens it;
// Delete drops it, and Shift+Delete, once confirmed, clears the history.
Item {
  id: clipboard

  property bool opened: false
  property string query: ""
  property int cursor: 0
  // The cursor is drawn once the keys or the pointer have put it somewhere:
  // a history just cleared has none, and Return first brings it back.
  property bool cursorShown: false
  property bool confirmingClear: false

  // What the picker shows for each entry, worked out again only when the
  // history has changed since.
  property var views: []
  property bool viewsStale: true

  // The shell, for the bar clock's hours, which a picture's time is on.
  property var shell: null
  readonly property bool twentyFour: ClockFormat.twentyFourIn(shell ? shell.shellConfig : null)
  onTwentyFourChanged: {
    viewsStale = true
    if (opened) refresh()
  }

  readonly property int rowHeight: Math.max(Style.space(50), Style.font.body + Style.font.caption + Style.spacing.rowPaddingX * 2)

  // The shell's summon, hide and toggle.
  function open(payload) {
    opened = true
    query = ""
    cursor = 0
    cursorShown = true
    refresh()
    Qt.callLater(picker.takeKeys)
  }

  function close() {
    keepHistory()
    opened = false
  }

  // ---------------------------------------------------------------- the rows

  // The rows for the history and the search, the cursor kept within them;
  // made again, they move under the pointer. A row is its entry's view
  // (ClipboardHistory.views), its picture a URL, without what a search
  // looks in. A picture is the history's own file, or `named`, a file
  // another program copied, which may be a pipe: that one is shown from a
  // copy (Commons/Pictures.qml).
  function refresh() {
    gate.rowsMoved()
    if (viewsStale) {
      views = ClipboardHistory.views(history.entries, twentyFour)
      viewsStale = false
    }
    rows.clear()
    for (const view of ClipboardHistory.rows(views, query, 50)) {
      const picture = view.picture ? Util.fileUrl(view.picture) : ""
      rows.append({ kind: view.kind, whole: view.whole, label: view.label, picture, named: view.kind === "file", path: view.path, mime: view.mime, place: view.place })
    }
    cursor = rows.count === 0 ? 0 : Math.max(0, Math.min(cursor, rows.count - 1))
    Qt.callLater(function () {
      if (rows.count > 0) list.positionViewAtIndex(clipboard.cursor, ListView.Contain)
    })
  }

  function search(text) {
    query = text
    cursor = 0
    cursorShown = true
    refresh()
  }

  // The cursor <delta> rows on: one row wraps round the ends, more stop at
  // them. With no cursor drawn, the first move puts it on the first row, or
  // the last.
  function move(delta) {
    if (rows.count === 0) return
    gate.rowsMoved()
    if (!cursorShown) {
      cursorShown = true
      cursor = delta < 0 ? rows.count - 1 : 0
    } else {
      cursor = Util.stepIndex(cursor, delta, rows.count)
    }
    list.positionViewAtIndex(cursor, ListView.Contain)
  }

  function moveTo(index) {
    if (rows.count === 0) return
    gate.rowsMoved()
    cursorShown = true
    cursor = Math.max(0, Math.min(index, rows.count - 1))
    list.positionViewAtIndex(cursor, ListView.Contain)
  }

  // The pointer takes the cursor only when it moves itself, not when a row
  // slides under it.
  function point(index, row, mouse) {
    if (!gate.moved(row, mouse)) return
    cursorShown = true
    cursor = index
  }

  // ---------------------------------------------------------------- the history

  // Drops the entry of row <index>; the cursor stays on the row that takes
  // its place, or on the last.
  function remove(index) {
    if (index < 0 || index >= rows.count) return
    history.drop(rows.get(index).place)
    if (rows.count <= 1) {
      cursor = 0
      cursorShown = false
    } else if (cursor >= rows.count - 1) {
      cursor = rows.count - 2
    }
    refresh()
  }

  function askClear() {
    if (history.entries.length === 0) return
    confirmingClear = true
  }

  function keepHistory() {
    confirmingClear = false
    gate.rowsMoved()
    Qt.callLater(picker.takeKeys)
  }

  function clear() {
    history.clear()
    cursor = 0
    cursorShown = false
    confirmingClear = false
    refresh()
    Qt.callLater(picker.takeKeys)
  }

  // Row <index> pasted, copied or opened by Nova's helpers, the picker
  // shut. An image goes from its file; text by its place in the history
  // and the md5 of its entryKey, which the helper checks, so that a copy
  // landing meanwhile, which moves every entry down one, is not taken for
  // it. The md5 and not the text, as anyone can read a command line.
  function use(index, how) {
    if (index < 0 || index >= rows.count) return
    var row = rows.get(index)
    opened = false
    var which = ["--history-index", String(row.place),
      "--history-md5", Qt.md5(ClipboardHistory.entryKey(history.entries[row.place]))]
    if (how === "open")
      Quickshell.execDetached(["nova-clipboard-open"].concat(which))
    else if (row.kind === "image")
      Quickshell.execDetached(["nova-clipboard-paste-file"].concat(how === "copy" ? ["--copy-only"] : [], [row.mime, row.path]))
    else if (row.whole)
      Quickshell.execDetached(["nova-clipboard-paste-text"].concat(how === "copy" ? ["--copy-only"] : [], which))
  }

  // The keys the search leaves: Delete, the arrows, Home and End, Return.
  function rowKeys(event) {
    var key = event.key
    var alt = event.modifiers & Qt.AltModifier
    var shift = event.modifiers & Qt.ShiftModifier
    if (key === Qt.Key_Delete) {
      if (shift) askClear()
      else remove(cursor)
    } else if (key === Qt.Key_Up || key === Qt.Key_Down || key === Qt.Key_PageUp || key === Qt.Key_PageDown) {
      move(key === Qt.Key_Up ? -1 : key === Qt.Key_Down ? 1 : key === Qt.Key_PageUp ? -6 : 6)
    } else if (key === Qt.Key_Home || key === Qt.Key_End) {
      moveTo(key === Qt.Key_Home ? 0 : rows.count - 1)
    } else if (key === Qt.Key_Return || key === Qt.Key_Enter) {
      if (!cursorShown) cursorShown = rows.count > 0
      else use(cursor, alt ? "open" : shift ? "copy" : "paste")
    } else {
      return
    }
    event.accepted = true
  }

  History {
    id: history
    onEntriesChanged: clipboard.viewsStale = true
    onUpdated: if (clipboard.opened) clipboard.refresh()
  }

  ListModel { id: rows }

  PointerMoveGate {
    id: gate
    within: picker.card
  }

  // ---------------------------------------------------------------- the card

  SearchPicker {
    id: picker
    surfaceName: "nova-clipboard"
    opened: clipboard.opened
    query: clipboard.query
    placeholder: "Search clipboard…"
    cardWidth: Style.space(875)
    cardHeight: Style.space(600)
    empty: rows.count === 0
    emptyGlyph: "\u{F014C}"
    emptyText: history.entries.length === 0 ? "Clipboard is empty" : "No matches for “" + clipboard.query + "”"

    onSearched: function (text) { clipboard.search(text) }
    onDismissed: clipboard.close()
    onKeyPressed: function (event) { clipboard.rowKeys(event) }

    dialog: ConfirmDialog {
      id: clearDialog
      parent: picker.card
      anchors.fill: parent
      z: 20
      asking: clipboard.confirmingClear
      question: "Delete entire clipboard history?"
      yes: "Delete"
      onKept: clipboard.keepHistory()
      onConfirmed: clipboard.clear()
    }

    // The entries, a line each.
    Item {
      width: parent.width / 2
      height: parent.height
      clip: true

      ListView {
        id: list
        anchors.fill: parent
        anchors.rightMargin: Style.spacing.panelPadding
        model: rows
        clip: true
        spacing: Style.space(4)
        boundsBehavior: Flickable.StopAtBounds

        delegate: Rectangle {
          id: row
          required property int index
          required property string kind
          required property string label
          required property string picture
          required property bool named

          readonly property bool hasCursor: clipboard.cursorShown && index === clipboard.cursor
          readonly property bool hasImage: picture.length > 0

          width: ListView.view.width
          height: clipboard.rowHeight
          radius: Style.cornerRadius
          color: hasCursor ? Commons.Color.menu.selectedBackground : "transparent"

          Row {
            anchors.fill: parent
            anchors.leftMargin: Style.space(12)
            anchors.rightMargin: Style.space(12)
            anchors.topMargin: Style.space(8)
            anchors.bottomMargin: Style.space(8)
            spacing: Style.space(10)

            // Decoded at the row's size: the entry is the image copied, a
            // screenshot or a photo, and the history is always loaded.
            // Hidden, the row leaves it out.
            Image {
              visible: row.hasImage
              width: height
              height: parent.height
              // picture-paths: a lone file's through Pictures.safe(), an
              // image copied from the clipboard's own store, which keeps
              // one only when its first bytes are of its type (capture.sh)
              source: row.named ? Pictures.safe(row.picture) : row.picture
              sourceSize: Qt.size(height, height)
              fillMode: Image.PreserveAspectFit
              asynchronous: Util.loadsAsync(source)
              smooth: true
            }

            // Files and images in grey, text as it is.
            Text {
              width: parent.width - (row.hasImage ? parent.height + parent.spacing : 0)
              height: parent.height
              verticalAlignment: Text.AlignVCenter
              textFormat: Text.PlainText
              text: row.label
              color: row.hasCursor ? Commons.Color.menu.selectedText : Commons.Color.menu.text
              opacity: row.kind === "image" || row.kind === "file" ? 0.72 : 1.0
              font.family: Style.font.menuFamily
              font.pixelSize: Style.font.title
              elide: Text.ElideRight
              wrapMode: Text.NoWrap
            }
          }

          MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onPositionChanged: function (mouse) {
              clipboard.point(row.index, row, mouse)
            }
            onClicked: {
              clipboard.cursorShown = true
              clipboard.cursor = row.index
              clipboard.use(row.index, "paste")
            }
          }
        }
      }

      // The touchpad scrolls the list as GTK does.
      TouchpadScroll {
        anchors.fill: list
        flickable: list
      }
    }

    // The entry under the cursor, whole: its text, or its image.
    Item {
      id: pane
      x: parent.width / 2
      width: parent.width / 2
      height: parent.height
      clip: true

      readonly property var entry: rows.count > 0 && clipboard.cursor >= 0 && clipboard.cursor < rows.count ? rows.get(clipboard.cursor) : null

      Rectangle {
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: Style.normalBorderWidth
        color: Util.alpha(Commons.Color.menu.border, 0.28)
      }

      // The entry's words, also a file's whose picture is not to be had (a
      // pipe, one over 5 MiB) or not yet.
      Text {
        anchors.fill: parent
        anchors.leftMargin: Style.spacing.panelPadding
        visible: pane.entry && (!pane.entry.picture || panePicture.status === Image.Null || panePicture.status === Image.Error)
        verticalAlignment: Text.AlignTop
        textFormat: Text.PlainText
        text: pane.entry ? pane.entry.whole : ""
        color: Commons.Color.menu.text
        font.family: Style.font.menuFamily
        font.pixelSize: Style.font.title
        wrapMode: Text.WrapAnywhere
        elide: Text.ElideRight
      }

      // At the pane's size, as the rows are at theirs.
      Image {
        id: panePicture
        anchors.fill: parent
        anchors.leftMargin: Style.spacing.panelPadding
        visible: pane.entry && pane.entry.picture
        // picture-paths: as a row's: a lone file's through Pictures.safe(),
        // an image copied from the clipboard's own store (capture.sh)
        source: pane.entry ? pane.entry.named ? Pictures.safe(pane.entry.picture) : pane.entry.picture : ""
        sourceSize: Qt.size(width, height)
        fillMode: Image.PreserveAspectFit
        verticalAlignment: Image.AlignTop
        asynchronous: Util.loadsAsync(source)
        smooth: true
      }
    }
  }
}
