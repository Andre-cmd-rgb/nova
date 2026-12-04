import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A group of settings under an optional title in small capitals.
//
// A section that holds a row that shows (a Line, a Toggle, a Block: an item
// with `settingsRow: true`) is one framed group, as macOS groups its
// settings: the controls' normal fill and border round all of its rows, the
// theme's corner (square in a square theme), each row parted from the one
// before by the panels' hairline, inset to the text, unless it is `joined`
// to it. The rows pad themselves inside the frame (they read `groupRows` on
// what holds them), and the title lines up with their text.
//
// A section that holds no row, only a button group, a chart or a few words
// (Power Mode, Screensaver After, the displays' arrangement), is bare: its
// pieces one under another under the title, as they are. Which it is follows
// from what shows, so a list that empties out (no devices) leaves its words
// bare, and one that fills is framed.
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
  // Where the hairlines go, from the top of the rows.
  property var _cuts: []
  property bool _footed: false

  function _measure() {
    var held = 0
    var cuts = []
    for (var i = 0; i < rows.children.length; i++) {
      var row = rows.children[i]
      if (!row.visible || row.settingsRow !== true) continue
      if (held > 0 && row.joined !== true) cuts.push(row.y)
      held++
    }
    rows.held = held
    _cuts = cuts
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
    leftPadding: section.framed ? group.edge.left + Style.spacing.rowPaddingX : 0
    bottomPadding: Style.space(8)
  }

  // A control's face in the normal state (as Ui/ControlFace paints it), or
  // nothing for a bare section.
  BorderSurface {
    id: group

    width: parent.width
    height: inset.top + rows.height + inset.bottom
    color: section.framed ? Style.normalFillFor(Commons.Color.foreground, Commons.Color.accent) : "transparent"
    frame: section.framed ? Border.controlSpec("normal", Commons.Color.foreground, Commons.Color.accent) : Border.none()
    radius: Style.cornerRadius

    Column {
      id: rows

      // Read by the rows in it: a row pads itself inside the frame, and a
      // slider's knob is ringed in the group's fill (groupPaper).
      readonly property bool groupRows: section.framed
      readonly property color groupPaper: Qt.tint(Commons.Color.background, group.color)
      property int held: 0

      x: group.inset.left
      y: group.inset.top
      width: Math.max(0, group.width - group.inset.left - group.inset.right)
      spacing: section.framed ? 0 : Style.space(8)
      onPositioningComplete: section._measure()
    }

    Repeater {
      model: section.framed ? section._cuts : []
      PanelSeparator {
        required property real modelData
        x: rows.x + Style.spacing.rowPaddingX
        y: rows.y + modelData
        width: rows.width - 2 * Style.spacing.rowPaddingX
      }
    }
  }

  Column {
    id: under
    width: parent.width
    topPadding: section._footed ? Style.space(8) : 0
    spacing: Style.space(4)
    onPositioningComplete: section._measureFooter()
  }
}
