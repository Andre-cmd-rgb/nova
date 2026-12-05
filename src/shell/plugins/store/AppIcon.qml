import QtQuick
import Quickshell
import qs.Commons
import qs.Ui

// An app's icon: the one the icon theme has by its name, which an installed
// app brings in every size; else the catalog's picture of it (128 pixels at
// most); else its initial on a tile.
Item {
  id: icon

  property var app: null
  property real size: Style.space(48)

  implicitWidth: size
  implicitHeight: size

  readonly property string source: {
    if (!app) return ""
    var themed = Pictures.icon(app.iconName)
    if (themed) return themed
    return app.icon ? Util.fileUrl(app.icon) : ""
  }

  Image {
    id: picture
    anchors.fill: parent
    // picture-paths: Pictures.icon(), a plain name's, or the catalog's
    // picture, which the App Center downloaded into its own cache
    source: icon.source
    sourceSize: Qt.size(Math.ceil(icon.size * 2), Math.ceil(icon.size * 2))
    fillMode: Image.PreserveAspectFit
    asynchronous: Util.loadsAsync(source)
    smooth: true
    mipmap: true
    visible: status === Image.Ready
  }

  InitialTile {
    anchors.fill: parent
    visible: picture.status !== Image.Ready
    name: icon.app ? String(icon.app.name || "") : ""
  }
}
