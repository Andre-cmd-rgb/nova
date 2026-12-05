import QtQuick
import qs.Commons

// The icon before a row's label (Settings' Line, Ui's Toggle): <source> is
// an image's (shell.appLibrary's iconSource()). In an app's row (<name>, the
// app's name) the app's initial on a tile (InitialTile.qml) stands in for an
// icon it has not got or that will not draw, as the menu and the App Center
// show it, so that the names of a list of apps start in one column, with
// an icon or without. Another row shows its icon only once it has loaded,
// and nothing in its place. <room> is what it takes before the label: the
// same while an app's icon loads, nothing for another row without one.
Item {
  id: icon

  property string source: ""
  property string name: ""
  readonly property bool drawn: !!picture.item && picture.item.status === Image.Ready
  readonly property bool shown: drawn || name !== ""
  readonly property real room: shown ? width + Style.space(10) : 0

  width: Style.font.iconLarge
  height: width
  visible: shown

  // Made only for a row with an icon.
  Loader {
    id: picture
    anchors.fill: parent
    active: icon.source !== ""
    sourceComponent: Image {
      fillMode: Image.PreserveAspectFit
      // Decoded at the screen's pixels, not blurred on a HiDPI screen.
      sourceSize.width: width * Screen.devicePixelRatio
      sourceSize.height: height * Screen.devicePixelRatio
      // picture-paths: the row's icon, as its owner hands it: an app's by
      // its desktop entry (AppLibrary), or one by a plain name
      source: icon.source
      asynchronous: Util.loadsAsync(source)
    }
  }

  // An app's initial, where its icon is none or will not draw; nothing
  // while it loads.
  InitialTile {
    anchors.fill: parent
    name: icon.name
    visible: icon.name !== "" && (!picture.item || picture.item.status === Image.Error || picture.item.status === Image.Null)
  }
}
