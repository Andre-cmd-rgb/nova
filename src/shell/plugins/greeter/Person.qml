import QtQuick
import Quickshell.Widgets
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// One of several people, picture and name: a button that picks them, lit while
// it is theirs to log in (<current>).
CursorSurface {
  id: tile

  required property string name
  property string face: ""

  signal picked()

  readonly property real side: Style.space(32)

  hasCursor: activeFocus || pointer.containsMouse
  activeFocusOnTab: true
  implicitWidth: words.x + words.width + Style.space(12)
  implicitHeight: side + 2 * Style.spacing.md

  Accessible.role: Accessible.RadioButton
  Accessible.name: name
  Accessible.checked: current

  Keys.onPressed: event => {
    if (event.key !== Qt.Key_Return && event.key !== Qt.Key_Enter && event.key !== Qt.Key_Space) return
    event.accepted = true
    picked()
  }

  ClippingRectangle {
    id: picture
    x: Style.spacing.md
    anchors.verticalCenter: parent.verticalCenter
    width: tile.side
    height: tile.side
    radius: Style.cornerRadius
    color: "transparent"

    Image {
      id: image
      anchors.fill: parent
      // picture-paths: the person's picture, a copy made for the login screen
      source: Util.fileUrl(tile.face)
      sourceSize.height: height * Screen.devicePixelRatio
      fillMode: Image.PreserveAspectCrop
      asynchronous: Util.loadsAsync(source)
    }

    InitialTile {
      anchors.fill: parent
      visible: image.status === Image.Null || image.status === Image.Error
      name: tile.name
    }
  }

  Text {
    id: words
    x: picture.x + picture.width + Style.space(10)
    anchors.verticalCenter: parent.verticalCenter
    width: Math.min(implicitWidth, Style.space(200))
    text: tile.name
    textFormat: Text.PlainText
    elide: Text.ElideRight
    color: Commons.Color.foreground
    font.family: Style.font.family
    font.pixelSize: Style.font.title
  }

  MouseArea {
    id: pointer
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    onClicked: tile.picked()
  }
}
