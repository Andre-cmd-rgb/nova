import QtQuick
import qs.Commons
import qs.Commons as Commons

// A screenshot the App Center downloaded, with round corners, on a plain
// ground until it is there.
Item {
  id: picture

  property string file: ""
  property int fillMode: Image.PreserveAspectCrop
  readonly property bool ready: image.status === Image.Ready && image.implicitHeight > 0
  readonly property real ratio: ready ? image.implicitWidth / image.implicitHeight : 16 / 10
  // What the page has behind it, which the corners are covered with: a mask
  // would be a texture for each picture.
  property color paper: Commons.Color.background
  readonly property int corner: Style.cornerRadius
  readonly property int ring: Math.ceil(corner / 2)

  Rectangle {
    anchors.fill: parent
    radius: picture.corner
    color: Qt.alpha(Commons.Color.foreground, 0.06)
  }

  Image {
    id: image
    anchors.fill: parent
    visible: opacity > 0
    opacity: picture.ready ? 1 : 0
    // picture-paths: a screenshot nova-apps-shots downloaded, and made a PNG
    // of in a sandbox unless it is Flathub's own thumbnail
    source: picture.file ? Util.fileUrl(picture.file) : ""
    sourceSize.height: Math.ceil(picture.height * 2)
    fillMode: picture.fillMode
    verticalAlignment: Image.AlignTop
    asynchronous: Util.loadsAsync(source)
    smooth: true
    mipmap: true
    clip: fillMode === Image.PreserveAspectCrop
    Behavior on opacity { NumberAnimation { duration: Style.motion.pop } }
  }

  Rectangle {
    visible: picture.ring > 0
    anchors.fill: parent
    anchors.margins: -picture.ring
    radius: picture.corner + picture.ring
    color: "transparent"
    border.width: picture.ring
    border.color: picture.paper
  }
  Rectangle {
    anchors.fill: parent
    radius: picture.corner
    color: "transparent"
    border.width: 1
    border.color: Qt.alpha(Commons.Color.foreground, 0.1)
  }
}
