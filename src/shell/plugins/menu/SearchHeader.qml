import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// The search at the top of the menu, the clipboard and the emoji picker: a
// magnifier, or the way back from a menu; then what is typed, or what there is
// to search, with the caret. What the card puts at the end goes in <end>.
Item {
  id: header

  required property MenuLook look
  property string title: ""
  property string typed: ""
  property bool inMenu: false
  property alias end: trailing.data

  signal back()

  height: look.headerHeight

  CentredGlyph {
    x: header.look.inset
    anchors.verticalCenter: parent.verticalCenter
    width: header.look.glyphSize
    height: width
    text: header.inMenu ? "\u{F0141}" : "\u{F0349}"
    color: header.look.quiet
    fontFamily: header.look.font
    fontSize: Style.font.iconLarge

    MouseArea {
      anchors.fill: parent
      anchors.margins: -header.look.inset
      enabled: header.inMenu
      cursorShape: Qt.PointingHandCursor
      onClicked: header.back()
      Accessible.role: Accessible.Button
      Accessible.name: "Back"
      Accessible.ignored: !header.inMenu
    }
  }

  Text {
    id: words
    readonly property int room: header.width - x - header.look.inset - caret.width - trailing.width
    x: header.look.inset + header.look.glyphSize + header.look.glyphGap
    width: Math.min(implicitWidth, room)
    anchors.verticalCenter: parent.verticalCenter
    textFormat: Text.PlainText
    text: header.typed || header.title + (/[?…]$/.test(header.title) ? "" : "…")
    color: header.typed ? header.look.ink : header.look.quiet
    font.family: header.look.font
    font.pixelSize: Style.font.heading
    elide: header.typed ? Text.ElideLeft : Text.ElideRight
  }

  Rectangle {
    id: caret
    x: header.typed ? words.x + words.width + width : words.x - width * 2
    anchors.verticalCenter: parent.verticalCenter
    width: Style.space(2)
    height: Style.space(20)
    color: Commons.Color.accent
  }

  Row {
    id: trailing
    anchors.right: parent.right
    anchors.rightMargin: header.look.inset
    anchors.verticalCenter: parent.verticalCenter
  }
}
