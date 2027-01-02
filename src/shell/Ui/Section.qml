import QtQuick
import qs.Commons
import qs.Commons as Commons

// A group of rows under a <title>. One that holds a row that shows (an item
// with `settingsRow: true`: ListRow, Toggle) is framed, with a hairline
// between its rows, from where each one's words start; a row <joined> to the
// one before has none, nor one that is lit. One without a row (a group of
// buttons, a chart) is bare, its pieces in the column the titles stand in.
// <footer> goes under the group: a note on all of it, a button that adds to
// it. <found> lights the whole group, as a search opened it.
Column {
  id: section

  property alias title: header.text
  default property alias content: rows.data
  property alias footer: under.data
  property bool found: false

  readonly property bool framed: rows.held > 0
  readonly property real textInset: Style.spacing.rowPaddingX

  width: parent ? parent.width : 0

  PanelSectionHeader {
    id: header
    visible: text !== ""
    // A printer's or a display's own name can be any length.
    width: parent.width
    leftPadding: section.textInset
    rightPadding: section.textInset
    bottomPadding: Style.spacing.md
  }

  ControlFace {
    id: group
    width: parent.width
    height: rows.height
    fillState: section.found ? "selected" : section.framed ? "group" : ""
    radius: Style.groupRadius

    Column {
      id: rows

      // Read by what it holds: a row pads itself inside the frame, and a
      // slider's knob is ringed in the group's fill.
      readonly property bool groupRows: section.framed
      readonly property color groupPaper: Qt.tint(Commons.Color.background, group.color)
      property int held: 0
      property var cuts: []

      function measure() {
        const shown = Array.from(children).filter(child => child.visible && child.settingsRow === true)
        held = shown.length
        cuts = shown.map((row, at) => ({ row: row, before: shown[at - 1], y: row.y })).filter(cut => cut.before && !cut.row.joined)
      }

      // The frame is drawn round the rows' own edge: a pixel of it beside them
      // would put every one of them, and what it holds, off the grid.
      x: section.framed ? 0 : section.textInset
      width: Math.max(0, group.width - 2 * x)
      spacing: section.framed ? 0 : Style.spacing.md
      onPositioningComplete: measure()
    }

    Repeater {
      model: section.framed ? rows.cuts : []
      PanelSeparator {
        strength: 0.07
        required property var modelData
        readonly property real start: modelData.row?.textX ?? Style.spacing.rowPaddingX
        x: rows.x + start
        y: modelData.y
        width: rows.width - start - Style.spacing.rowPaddingX
        visible: ![modelData.row, modelData.before].some(row => row?.lit === true || row?.found === true)
      }
    }
  }

  Column {
    id: under
    readonly property bool held: Array.from(children).some(child => child.visible && child.height > 0)
    x: section.textInset
    width: Math.max(0, parent.width - section.textInset)
    height: Style.onGrid(implicitHeight)
    topPadding: held ? Style.spacing.md : 0
    spacing: Style.spacing.xs
  }
}
