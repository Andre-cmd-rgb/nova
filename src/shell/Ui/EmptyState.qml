import QtQuick
import qs.Commons
import qs.Commons as Commons

// What an empty place says: a <glyph>, a <title> in a few words, a <hint> of
// what to do, and what it holds under them, a button mostly. It stands in the
// middle of what holds it.
Column {
  id: empty

  property string glyph: ""
  property string title: ""
  property string hint: ""
  property color ink: Commons.Color.foreground
  property color paper: Commons.Color.background
  property string family: Style.font.family

  anchors.centerIn: parent
  width: Math.min(parent ? parent.width - 2 * Style.spacing.huge : Infinity, Style.space(320))
  spacing: Style.spacing.md

  Accessible.role: Accessible.StaticText
  Accessible.name: title
  Accessible.description: hint

  CentredGlyph {
    anchors.horizontalCenter: parent.horizontalCenter
    visible: text !== ""
    width: fontSize
    height: fontSize
    text: empty.glyph
    color: Commons.Color.quieter(empty.ink, empty.paper, 0.5)
    fontFamily: empty.family
    fontSize: Style.font.displayLarge
  }

  Text {
    width: parent.width
    horizontalAlignment: Text.AlignHCenter
    text: empty.title
    textFormat: Text.PlainText
    wrapMode: Text.Wrap
    maximumLineCount: 2
    elide: Text.ElideRight
    color: empty.ink
    font.family: empty.family
    font.pixelSize: Style.font.title
    font.bold: true
  }

  Text {
    width: parent.width
    horizontalAlignment: Text.AlignHCenter
    visible: text !== ""
    bottomPadding: Style.spacing.md
    text: empty.hint
    textFormat: Text.PlainText
    wrapMode: Text.Wrap
    color: Commons.Color.quieter(empty.ink, empty.paper, 0.7)
    font.family: empty.family
    font.pixelSize: Style.font.body
  }
}
