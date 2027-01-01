import QtQuick
import qs.Commons
import qs.Commons as Commons

// A theme as the desktop will look in it: <picture>, its wallpaper's tile, and
// a window in the colours of <theme>, one of nova-settings' themes. The theme
// picker's are drawn by nova-theme, after theme/wordmark/preview.svg.tpl.
Rectangle {
  id: face

  property var theme: ({})
  property string picture: ""
  readonly property color accent: theme.accent || Commons.Color.accent

  color: theme.background || Commons.Color.background

  Image {
    anchors.fill: parent
    // picture-paths: nova-theme's thumbnail for a tile, which it made in
    // its own state folder (Commons/Backgrounds.qml)
    source: face.picture !== "" ? Util.fileUrl(face.picture) : ""
    sourceSize: Qt.size(Math.round(width * 2), Math.round(height * 2))
    fillMode: Image.PreserveAspectCrop
    asynchronous: Util.loadsAsync(source)
    mipmap: true
  }

  Rectangle {
    x: Math.round(face.width * 0.1)
    y: Math.round(face.height * 0.24)
    width: Math.round(face.width * 0.5)
    height: Math.round(face.height * 0.56)
    radius: Style.smallRadius
    color: face.color
    border.width: 1
    border.color: face.accent

    Column {
      id: lines
      anchors.verticalCenter: parent.verticalCenter
      x: Style.space(8)
      width: parent.width - 2 * x
      spacing: Style.space(5)
      Repeater {
        model: [0.45, 0.9, 0.7]
        delegate: Rectangle {
          required property int index
          required property real modelData
          width: Math.round(lines.width * modelData)
          height: Style.space(3)
          radius: height / 2
          color: index === 0 ? face.accent : Qt.alpha(face.theme.foreground || Commons.Color.foreground, 0.6)
        }
      }
    }
  }
}
