import QtQuick
import qs.Commons

// An app's icon before a row's label (Settings' Line, Ui's Toggle): <source>
// is an image's (shell.appLibrary's iconSource()). It shows only once the
// image has loaded, so a row whose icon cannot be drawn shows none, and
// <room> is what it takes before the label: nothing while it is not shown.
// Not the App Center's AppIcon (store/AppIcon.qml), which draws an initial
// for an app with no icon.
Item {
  id: icon

  property string source: ""
  readonly property bool shown: !!picture.item && picture.item.status === Image.Ready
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
      source: icon.source
      asynchronous: true
    }
  }
}
