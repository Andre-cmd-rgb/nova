import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A group of settings under an optional title in small capitals.
//
// One that holds rows that show (a Line, a Toggle, a Block: an item with
// `settingsRow: true`) is framed, a hairline between each row and the next
// unless that one is `joined` to it. One that holds none, only a group of
// buttons, a chart or a few words, is bare. Either way every title, every
// row's words and every note start in one column (<textInset>), so that a
// page's sections line up.
//
// <footer> goes under the group: a note on the whole of it, or a button that
// adds to its list, anchored to the right. Words that belong to a row go in
// a Block with it.
Column {
  id: section

  property alias title: header.text
  default property alias content: rows.data
  property alias footer: under.data
  // Why a change made here failed; "" for none. Settings sets it.
  property string failure: ""
  // The row a search opened, lit while it is this, or the section itself.
  property Item found: null

  readonly property bool framed: rows.held > 0
  readonly property var _frame: Border.controlSpec("normal", Commons.Color.foreground, Commons.Color.accent)
  readonly property real textInset: _frame.widths.left + Style.spacing.rowPaddingX
  readonly property real _textInsetRight: _frame.widths.right + Style.spacing.rowPaddingX
  // The hairlines: how far down each is, the row under it and the one over.
  property var _cuts: []
  property bool _footed: false

  function _measure() {
    let held = 0
    const cuts = []
    let before = null
    for (const row of rows.children) {
      if (!row.visible || row.settingsRow !== true) continue
      if (before && row.joined !== true) cuts.push({ y: row.y, row: row, before: before })
      before = row
      held++
    }
    rows.held = held
    _cuts = cuts
  }

  // A row chosen (Printers') or found has no hairline next to it.
  function _lit(row) {
    return !!row && (row.lit === true || row === section.found)
  }

  width: parent ? parent.width : 0

  PanelSectionHeader {
    id: header
    visible: text.length > 0
    leftPadding: section.textInset
    bottomPadding: Style.space(8)
  }

  BorderSurface {
    id: group

    width: parent.width
    height: inset.top + rows.height + inset.bottom
    color: section.framed ? Style.normalFillFor(Commons.Color.foreground, Commons.Color.accent) : "transparent"
    frame: section.framed ? section._frame : Border.none()
    radius: Style.cornerRadius

    Rectangle {
      id: light
      // The last one found, which fades once none is.
      property Item row: null
      readonly property bool whole: !row || row.parent !== rows
      readonly property real gap: whole ? 0 : Style.smallRadius
      objectName: "found"
      x: whole ? 0 : group.inset.left + gap
      y: whole ? 0 : rows.y + row.y + gap
      width: whole ? group.width : rows.width - 2 * gap
      height: whole ? group.height : row.height - 2 * gap
      radius: whole ? group.radius : Style.smallRadius
      color: Style.selectedFill
      opacity: section.found ? 1 : 0
      visible: opacity > 0
      Behavior on opacity { NumberAnimation { duration: section.found ? Style.motion.quick : Style.motion.fade } }

      Connections {
        target: section
        function onFoundChanged() { if (section.found) light.row = section.found }
      }
    }

    Column {
      id: rows

      // Read by the rows in it: a row pads itself inside the frame, and a
      // slider's knob is ringed in the group's fill.
      readonly property bool groupRows: section.framed
      readonly property color groupPaper: Qt.tint(Commons.Color.background, group.color)
      property int held: 0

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
        // From where the words of the row under it start.
        readonly property real from: modelData.row && modelData.row.textX !== undefined ? modelData.row.textX : Style.spacing.rowPaddingX
        x: rows.x + from
        y: rows.y + modelData.y
        width: rows.width - from - Style.spacing.rowPaddingX
        visible: !section._lit(modelData.row) && !section._lit(modelData.before)
      }
    }
  }

  Column {
    id: under
    x: section.textInset
    width: Math.max(0, parent.width - section.textInset)
    topPadding: section._footed ? Style.space(8) : 0
    spacing: Style.space(4)
    onPositioningComplete: section._footed = Array.from(children).some(child => child.visible && child.height > 0)
  }

  Caption {
    x: section.textInset
    width: Math.max(0, parent.width - section.textInset - section._textInsetRight)
    topPadding: Style.space(8)
    visible: text !== ""
    text: section.failure
    color: Commons.Color.urgent
    Accessible.role: Accessible.AlertMessage
  }
}
