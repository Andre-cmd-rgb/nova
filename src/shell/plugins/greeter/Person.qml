import QtQuick
import Quickshell.Widgets
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// One person, picture and name. Among others (<several>) a button that picks
// them, lit while it is theirs to log in; alone, only who it is.
CursorSurface {
  id: tile

  required property var person
  property bool several: false

  signal picked()

  readonly property real side: Style.space(32)

  current: several && person.chosen === true
  hasCursor: several && (activeFocus || pointer.containsMouse)
  foreground: Commons.Color.lock.text
  activeFocusOnTab: several
  implicitWidth: name.x + name.width + Style.space(12)
  implicitHeight: side + 2 * Style.spacing.md

  Accessible.role: several ? Accessible.RadioButton : Accessible.StaticText
  Accessible.name: person.name
  Accessible.checked: current

  Keys.onPressed: event => {
    if (!several || (event.key !== Qt.Key_Return && event.key !== Qt.Key_Enter && event.key !== Qt.Key_Space)) return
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
      id: face
      anchors.fill: parent
      // picture-paths: the person's picture, a copy made for the login screen
      source: Util.fileUrl(tile.person.face)
      sourceSize.height: height * Screen.devicePixelRatio
      fillMode: Image.PreserveAspectCrop
      asynchronous: Util.loadsAsync(source)
    }

    InitialTile {
      anchors.fill: parent
      visible: face.status === Image.Null || face.status === Image.Error
      name: tile.person.name
    }
  }

  Text {
    id: name
    x: picture.x + picture.width + Style.space(10)
    anchors.verticalCenter: parent.verticalCenter
    width: Math.min(implicitWidth, Style.space(200))
    text: tile.person.name
    textFormat: Text.PlainText
    elide: Text.ElideRight
    color: Commons.Color.lock.text
    font.family: Style.font.family
    font.pixelSize: Style.font.title
  }

  MouseArea {
    id: pointer
    anchors.fill: parent
    enabled: tile.several
    hoverEnabled: tile.several
    cursorShape: Qt.PointingHandCursor
    onClicked: tile.picked()
  }
}
