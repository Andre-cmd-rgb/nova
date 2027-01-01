import QtQuick
import Quickshell
import qs.Commons

// Tiles to choose one from, in an even grid as wide as its room: <across> of
// them, half as many in a narrow window. One Tab stop: the arrows walk along
// the tiles, and Return or Space takes one.
Grid {
  id: tiles

  property int across: 6
  readonly property var all: Array.from(children).filter(child => child.isTile === true)
  // The tile the keys are at, null without the focus; ringed once they are
  // used, and not for a click.
  property Item at: null
  property bool keyed: false

  readonly property real gap: Style.space(12)
  // In whole pixels of the screen, for edges that are sharp at any scale.
  readonly property real ratio: QsWindow.window?.devicePixelRatio || 1
  readonly property real cell: Math.max(1, Math.floor((width - (columns - 1) * gap) / columns * ratio) / ratio)

  width: parent ? parent.width : 0
  columns: width >= across * Style.space(64) + (across - 1) * gap ? across : Math.ceil(across / 2)
  rowSpacing: gap
  // What the whole pixels of the tiles leave over goes between them.
  columnSpacing: columns > 1 ? Math.floor((width - columns * cell) / (columns - 1) * ratio) / ratio : 0

  // Not taken back while it has the focus, which Qt refuses.
  activeFocusOnTab: all.length > 0 || activeFocus
  onActiveFocusChanged: {
    keyed = activeFocus
    at = activeFocus ? all.find(tile => tile.chosen) || all[0] || null : null
  }
  Accessible.role: Accessible.List
  Accessible.name: Util.nameAbove(tiles)

  function clicked(tile) {
    forceActiveFocus()
    at = tile
    keyed = false
    tile.take()
  }

  Keys.onPressed: event => {
    const by = event.key === Qt.Key_Left ? -1 : event.key === Qt.Key_Right ? 1 : event.key === Qt.Key_Up ? -columns : event.key === Qt.Key_Down ? columns : 0
    const takes = event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space
    if (by) at = all[all.indexOf(at) + by] || at
    else if (takes && at) at.take()
    else return
    keyed = true
    event.accepted = true
  }
}
