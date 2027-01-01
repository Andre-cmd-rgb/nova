import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A word of the file picker's to click: a place in the sidebar, a part of the
// path, a column's title. A button, but for its words, which begin where the
// words above and below do and are cut short where there is no room. <lit> is
// the one in use. With a <glyph> it is a row as SidebarRow's.
Button {
  id: entry

  property string label: ""
  property string glyph: ""
  property bool strong: lit
  property bool quiet: false
  property int align: Text.AlignLeft

  tabStop: true
  implicitWidth: Math.ceil(words.implicitWidth) + words.x + Style.spacing.md
  implicitHeight: Math.max(glyph !== "" ? Style.spacing.rowHeight : Style.spacing.controlHeight, words.implicitHeight)

  Accessible.role: Accessible.Button
  Accessible.name: label
  Accessible.onPressAction: clicked()

  CentredGlyph {
    id: picture
    visible: entry.glyph !== ""
    x: Style.spacing.md
    anchors.verticalCenter: parent.verticalCenter
    width: visible ? Style.space(20) : 0
    height: width
    text: entry.glyph
    color: entry.lit ? Commons.Color.accent : Commons.Color.foreground
    fontSize: Style.font.icon
  }

  Text {
    id: words
    x: picture.visible ? picture.x + picture.width + Style.spacing.controlGap : Style.spacing.md
    width: entry.width - x - Style.spacing.md
    anchors.verticalCenter: parent.verticalCenter
    horizontalAlignment: entry.align
    text: entry.label
    textFormat: Text.PlainText
    elide: Text.ElideRight
    maximumLineCount: 1
    color: entry.quiet ? Commons.Color.mutedText : Commons.Color.foreground
    font.family: Style.font.family
    font.pixelSize: Style.font.body
    font.bold: entry.strong
  }
}
