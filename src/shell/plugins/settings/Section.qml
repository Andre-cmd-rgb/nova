import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A group of settings under an optional title in small capitals.
//
// A section that holds a row that shows (a Line, a Toggle, a Block: an item
// with `settingsRow: true`) is one framed group, as macOS groups its
// settings: the controls' normal fill and border round all of its rows, in
// the theme's corner (square in a square theme). The panels' hairline parts
// each row from the one before, unless the row is `joined` to it; it starts
// at the row's <textX>, where its words start (past an icon: a printer's, an
// app's), and ends at the text's right. A row lit as the one chosen (<lit>:
// Printers') or as the one a search opened (<found>: Line, Toggle and Block
// have it) hides the hairlines next to it, as macOS does. The rows pad
// themselves inside the frame (they read `groupRows` on what holds them).
//
// A section that holds no row, only a button group, a chart or a few words
// (Power Mode, Lock When Unused For, the displays' arrangement), is bare: its
// pieces one under another under the title, inset as a framed row's text
// is. Which it is follows from what shows, so a list that empties out (no
// devices) leaves its words bare, and one that fills is framed. Every
// title, a framed section's or a bare one's, and every note under a group,
// stands in that one column (<textInset>), so that a page's sections line
// up whichever they are.
//
// <footer> goes under the group: a note on the whole of it, or a button
// that adds to its list ("Add Layout…"), anchored to the right. Words that
// belong to a row go in a Block with it, which pads them as a row: one
// beside the rows would be drawn against the frame
// (tests/unit/shell/settings-rows.bats finds one).
Column {
  id: section

  property alias title: header.text
  default property alias content: rows.data
  property alias footer: under.data

  readonly property bool framed: rows.held > 0
  // The frame a framed section draws, and the column its rows' text stands
  // in, from the section's edge: every title's, and a bare section's pieces'.
  readonly property var _frame: Border.controlSpec("normal", Commons.Color.foreground, Commons.Color.accent)
  readonly property real textInset: _frame.widths.left + Style.spacing.rowPaddingX
  readonly property real _textInsetRight: _frame.widths.right + Style.spacing.rowPaddingX
  // Where the hairlines go: down from the top of the rows, with the row
  // under each and the one over it.
  property var _cuts: []
  property bool _footed: false

  function _measure() {
    var held = 0
    var cuts = []
    var before = null
    for (var i = 0; i < rows.children.length; i++) {
      var row = rows.children[i]
      if (!row.visible || row.settingsRow !== true) continue
      if (held > 0 && row.joined !== true) cuts.push({ y: row.y, row: row, before: before })
      before = row
      held++
    }
    rows.held = held
    _cuts = cuts
  }

  // Where a hairline starts: at the text of the row under it.
  function _cutX(cut) {
    return cut.row && cut.row.textX !== undefined ? cut.row.textX : Style.spacing.rowPaddingX
  }

  // Whether a hairline shows: not next to a row lit.
  function _cutShown(cut) {
    return !_lit(cut.row) && !_lit(cut.before)
  }

  function _lit(row) {
    return !!row && (row.lit === true || row.found === true)
  }

  function _measureFooter() {
    var shown = false
    for (var i = 0; i < under.children.length; i++)
      if (under.children[i].visible && under.children[i].height > 0) shown = true
    _footed = shown
  }

  width: parent ? parent.width : 0

  PanelSectionHeader {
    id: header
    visible: text.length > 0
    leftPadding: section.textInset
    bottomPadding: Style.space(8)
  }

  // A control's face in the normal state (as Ui/ControlFace paints it), or
  // nothing for a bare section.
  BorderSurface {
    id: group

    width: parent.width
    height: inset.top + rows.height + inset.bottom
    color: section.framed ? Style.normalFillFor(Commons.Color.foreground, Commons.Color.accent) : "transparent"
    frame: section.framed ? section._frame : Border.none()
    radius: Style.cornerRadius

    Column {
      id: rows

      // Read by the rows in it: a row pads itself inside the frame, and a
      // slider's knob is ringed in the group's fill (groupPaper).
      readonly property bool groupRows: section.framed
      readonly property color groupPaper: Qt.tint(Commons.Color.background, group.color)
      property int held: 0

      // Framed, the rows pad themselves; bare, the pieces stand in the
      // text's column.
      x: section.framed ? group.inset.left : section.textInset
      y: group.inset.top
      width: Math.max(0, section.framed ? group.width - group.inset.left - group.inset.right
        : group.width - section.textInset - section._textInsetRight)
      spacing: section.framed ? 0 : Style.space(8)
      onPositioningComplete: section._measure()
    }

    Repeater {
      model: section.framed ? section._cuts : []
      PanelSeparator {
        required property var modelData
        x: rows.x + section._cutX(modelData)
        y: rows.y + modelData.y
        width: rows.width - section._cutX(modelData) - Style.spacing.rowPaddingX
        visible: section._cutShown(modelData)
      }
    }
  }

  // A note starts in the text's column; a button anchored to the right
  // ends at the group's edge.
  Column {
    id: under
    x: section.textInset
    width: Math.max(0, parent.width - section.textInset)
    topPadding: section._footed ? Style.space(8) : 0
    spacing: Style.space(4)
    onPositioningComplete: section._measureFooter()
  }
}
