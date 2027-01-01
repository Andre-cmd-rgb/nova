import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons

// How the menu looks: the [menu] colours of shell.toml and its measures, in
// one place for the window and its rows.
QtObject {
  readonly property string font: Style.font.menuFamily

  readonly property color paper: Commons.Color.menu.background
  readonly property color ink: Commons.Color.menu.text
  // What is there to be read second.
  readonly property color quiet: Commons.Color.quieter(ink, paper, 0.6)
  readonly property color shade: Commons.Color.menu.scrim
  readonly property color cursorPaper: Commons.Color.menu.selectedBackground
  readonly property color cursorInk: Commons.Color.menu.selectedText
  readonly property var frame: Border.surfaceSpec("menu", "border", Commons.Color.menu.border, Style.surfaceBorderWidth)
  readonly property var cursorFrame: Border.surfaceSpec("menu", "selected-border", Commons.Color.menu.selectedBorder, 0)

  readonly property int radius: Style.cornerRadius
  // Slim, as a menu's words are short. What lists text of any length is wide:
  // the clipboard, the emoji picker, a chooser whose options have a line under
  // them.
  readonly property int width: Style.space(340)
  readonly property int wide: Style.space(460)
  // Around the card's content. The rows' own padding comes on top, so that
  // the search and the rows begin in one column.
  readonly property int padding: Style.space(12)
  readonly property int headerHeight: Style.space(44)
  readonly property int headerGap: Style.space(4)

  // A row, and one with a line under its label; between two; and the divider
  // above the files of a search.
  readonly property int rowHeight: Style.space(44)
  readonly property int tallRowHeight: Style.space(52)
  readonly property int rowGap: Style.space(4)
  readonly property int dividerHeight: Style.space(16)
  // How much of the first row below the fold shows: enough to read as a row
  // cut short rather than a border.
  readonly property int peek: Math.round(rowHeight * 0.55)

  // In a row: the room at its ends, the column of the glyph or the icon, and
  // the gap after it.
  readonly property int inset: Style.space(12)
  readonly property int glyphSize: Style.space(24)
  readonly property int glyphGap: Style.space(12)
  readonly property int lineGap: Style.space(2)

  // The size of <window> or, until the compositor has given it one, of the
  // screen it will fill: it is laid out once, and drawn right at once.
  function sizeOf(window) {
    const screen = window.screen || Quickshell.screens[0]
    return window.height > 0 || !screen ? Qt.size(window.width, window.height) : Qt.size(screen.width, screen.height)
  }

  // Scrolls <list> to show its row <at>, and the next one's peek past it: a
  // row flush with the edge would hide that there is more.
  function reveal(list, at) {
    if (at >= list.count) return
    list.positionViewAtIndex(at, ListView.Contain)
    const row = list.itemAtIndex(at)
    if (!row || list.height < row.height) return
    const margin = peek + rowGap
    const lowest = list.originY + list.contentHeight - list.height
    const shown = Math.max(row.y + row.height + margin - list.height, Math.min(list.contentY, row.y - margin))
    list.contentY = Math.max(list.originY, Math.min(lowest, shown))
  }

  // The measures listHeight() reads.
  readonly property var rows: ({ row: rowHeight, tall: tallRowHeight, gap: rowGap, divider: dividerHeight, peek: peek })
}
