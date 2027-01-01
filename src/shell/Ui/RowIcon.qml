import QtQuick
import qs.Commons

// The picture before a row's label: <source> is an image's. In an app's row
// (<name>) the app's initial stands in for an icon it has not got or that
// will not draw; another row shows its icon once it has loaded, and nothing
// in its place. <room> is what it takes before the label.
Item {
  id: icon

  property string source: ""
  property string name: ""
  readonly property bool drawn: picture.item?.status === Image.Ready
  readonly property bool shown: drawn || name !== ""
  readonly property real room: shown ? width + Style.spacing.lg : 0

  width: Style.font.iconLarge
  height: width
  visible: shown

  Loader {
    id: picture
    anchors.fill: parent
    active: icon.source !== ""
    sourceComponent: Image {
      fillMode: Image.PreserveAspectFit
      sourceSize: Qt.size(width * Screen.devicePixelRatio, height * Screen.devicePixelRatio)
      // picture-paths: the row's icon, as its owner hands it: an app's by
      // its desktop entry (AppLibrary), or one by a plain name
      source: icon.source
      asynchronous: Util.loadsAsync(source)
    }
  }

  InitialTile {
    anchors.fill: parent
    name: icon.name
    visible: icon.name !== "" && [undefined, Image.Error, Image.Null].includes(picture.item?.status)
  }
}
