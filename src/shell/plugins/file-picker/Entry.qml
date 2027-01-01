import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A word of the file picker's to click: a place in the sidebar, a part of the
// path, a column's title. With <here> it is the one in use.
Pressable {
  id: entry

  property string text: ""
  property string glyph: ""
  property bool here: false
  property bool strong: here
  property bool quiet: false
  property int align: Text.AlignLeft

  tabStop: true
  fade: Style.motion.quick
  fillState: _pointer.pressed ? "pressed" : _ringed ? "focus" : _pointer.containsMouse ? "hover-cursor" : here ? "selected" : ""
  edgeState: _ringed ? "focus" : ""
  implicitWidth: Math.ceil(words.implicitWidth) + words.x + Style.spacing.md
  implicitHeight: Math.max(Style.spacing.controlHeight, words.implicitHeight)

  Accessible.role: Accessible.Button
  Accessible.name: text
  Accessible.onPressAction: clicked()

  Text {
    id: picture
    visible: entry.glyph !== ""
    x: Style.spacing.md
    anchors.verticalCenter: parent.verticalCenter
    width: visible ? Math.max(Style.space(20), implicitWidth) : 0
    horizontalAlignment: Text.AlignHCenter
    text: entry.glyph
    textFormat: Text.PlainText
    color: entry.here ? Commons.Color.accent : Commons.Color.foreground
    font.family: Style.font.family
    font.pixelSize: Style.font.icon
  }

  Text {
    id: words
    x: picture.visible ? picture.x + picture.width + Style.spacing.controlGap : Style.spacing.md
    width: entry.width - x - Style.spacing.md
    anchors.verticalCenter: parent.verticalCenter
    horizontalAlignment: entry.align
    text: entry.text
    textFormat: Text.PlainText
    elide: Text.ElideRight
    maximumLineCount: 1
    color: entry.quiet ? Commons.Color.mutedText : Commons.Color.foreground
    font.family: Style.font.family
    font.pixelSize: Style.font.body
    font.bold: entry.strong
  }
}
