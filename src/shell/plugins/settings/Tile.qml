import QtQuick
import qs.Commons
import qs.Commons as Commons

// One of Tiles: what is put in it, in round corners, with a hairline round
// it, the accent's ring while it is the one in use, and its name under it or
// for a screen reader alone.
Item {
  id: tile

  property string name: ""
  property bool named: false
  property bool chosen: false
  default property alias content: face.data

  signal picked()

  readonly property bool isTile: true
  readonly property bool lit: parent ? parent.keyed && parent.at === tile : false

  function take() {
    if (!chosen) picked()
  }

  width: parent ? parent.cell : 0
  height: face.height + (named ? Style.onGrid(label.height + Style.space(6)) : 0)
  Accessible.role: Accessible.RadioButton
  Accessible.name: name
  Accessible.checked: chosen
  Accessible.focused: lit
  Accessible.onPressAction: take()

  Item {
    id: face
    width: parent.width
    height: Style.onPixel(width * 10 / 16, tile.parent ? tile.parent.ratio : 1)
    clip: true
  }

  // The corners: what is outside them painted as the page is, which needs no
  // layer to cut the picture.
  Item {
    anchors.fill: face
    visible: Style.cornerRadius > 0
    clip: true
    Rectangle {
      anchors { fill: parent; margins: -border.width }
      radius: Style.cornerRadius + border.width
      color: "transparent"
      border { width: Math.ceil(Style.cornerRadius); color: Commons.Color.background }
    }
  }

  Rectangle {
    anchors.fill: face
    radius: Style.cornerRadius
    color: "transparent"
    border { width: 1; color: Qt.alpha(Commons.Color.foreground, pointer.hovered ? 0.4 : 0.15) }
  }

  Rectangle {
    objectName: "ring"
    readonly property real out: Style.space(2) + border.width
    anchors { fill: face; margins: -out }
    visible: tile.chosen || tile.lit
    radius: Style.cornerRadius > 0 ? Style.cornerRadius + out : 0
    color: "transparent"
    border { width: Style.chosenBorderWidth; color: tile.lit ? Commons.Color.foreground : Commons.Color.accent }
  }

  Text {
    id: label
    anchors { top: face.bottom; topMargin: Style.space(6) }
    width: parent.width
    visible: tile.named
    text: tile.name
    color: Commons.Color.foreground
    font.family: Style.font.family
    font.pixelSize: Style.font.caption
    horizontalAlignment: Text.AlignHCenter
    wrapMode: Text.Wrap
    maximumLineCount: 2
    elide: Text.ElideRight
    textFormat: Text.PlainText
  }

  HoverHandler { id: pointer; cursorShape: Qt.PointingHandCursor }
  TapHandler { onTapped: tile.parent.clicked(tile) }
}
