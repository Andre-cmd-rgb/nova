import QtQuick
import qs.Commons
import qs.Commons as Commons

// The top of a bar panel: its glyph, large, its title over a <note> in small
// capitals (the state, in a few words), and at the far end whatever the panel
// puts in <end>. A <dimmed> glyph is for what is off.
Item {
  id: header

  property string glyph: ""
  property color glyphColor: ink
  property bool dimmed: false
  property string title: ""
  property string note: ""
  property alias noteOpacity: noteLine.opacity
  property color ink: Commons.Color.foreground
  property string family: Style.font.family
  property alias end: endSlot.data

  width: parent ? parent.width : implicitWidth
  implicitHeight: Math.max(Style.space(36), words.height, endSlot.height)

  Accessible.role: Accessible.Heading
  Accessible.name: title
  Accessible.description: note

  CentredGlyph {
    id: mark
    width: Style.space(28)
    height: parent.height
    text: header.glyph
    color: header.dimmed ? Commons.Color.quieter(header.glyphColor, Commons.Color.popups.background, 0.5) : header.glyphColor
    fontFamily: header.family
    fontSize: Style.font.display
  }

  Column {
    id: words
    anchors.verticalCenter: parent.verticalCenter
    // Over the names of a menu's rows.
    x: mark.width + Style.spacing.md
    width: Math.max(0, header.width - x - (endSlot.width > 0 ? endSlot.width + Style.spacing.lg : 0))
    spacing: Style.spacing.xxs

    Text {
      width: parent.width
      visible: text !== ""
      text: header.title
      textFormat: Text.PlainText
      horizontalAlignment: Text.AlignLeft
      elide: Text.ElideRight
      color: header.ink
      font.family: header.family
      font.pixelSize: Style.font.title
      font.bold: true
    }

    Text {
      id: noteLine
      width: parent.width
      visible: text !== ""
      text: header.note.toUpperCase()
      textFormat: Text.PlainText
      horizontalAlignment: Text.AlignLeft
      elide: Text.ElideRight
      color: Commons.Color.quieter(header.ink, Commons.Color.popups.background, 0.7)
      font.family: header.family
      font.pixelSize: Style.font.caption
      font.bold: true
      font.letterSpacing: Style.font.capsSpacing
    }
  }

  Item {
    id: endSlot
    anchors.right: parent.right
    anchors.verticalCenter: parent.verticalCenter
    width: childrenRect.width
    height: childrenRect.height
  }
}
