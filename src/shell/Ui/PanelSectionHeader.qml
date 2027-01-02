import QtQuick
import qs.Commons
import qs.Commons as Commons

// The caption over a section of a panel or of Settings ("Sources"). It can
// hold a network's or a device's name, so it is never read as markup.
Text {
  property color foreground: Commons.Color.foreground
  property string fontFamily: Style.font.words

  font.family: fontFamily
  font.pixelSize: Style.font.bodySmall
  font.weight: Font.DemiBold
  color: Commons.Color.quieter(foreground, Commons.Color.popups.background, 0.7)
  textFormat: Text.PlainText
  elide: Text.ElideRight
  // Over its rows also in Arabic or Hebrew.
  horizontalAlignment: Text.AlignLeft
  // A glyph can rise above its line, and a list that clips would cut it.
  topPadding: Math.ceil(font.pixelSize * 0.15)
  height: Style.onGrid(implicitHeight)
  Accessible.role: Accessible.Heading
  Accessible.name: text
}
