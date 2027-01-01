import QtQuick
import QtQuick.Templates as T
import qs.Commons
import qs.Commons as Commons

// How far down <view> is: a thin bar at its edge while it moves and a moment
// longer, wider under the pointer, which can drag it. At rest it is gone, and
// its place is that of what lies under it.
T.ScrollBar {
  id: bar

  property Flickable view: null

  readonly property bool held: hovered || pressed
  readonly property bool shown: size < 1 && (linger.running || held)

  parent: view
  z: 1
  x: view ? view.width - width : 0
  width: Style.space(12)
  height: view ? view.height : 0
  padding: Style.space(4)
  leftPadding: held ? 0 : Style.space(4)
  orientation: Qt.Vertical
  hoverEnabled: true
  size: view ? view.visibleArea.heightRatio : 1
  position: view ? view.visibleArea.yPosition : 0
  minimumSize: height > 0 ? Math.min(1, Style.space(32) / height) : 0

  visible: opacity > 0
  opacity: shown ? 1 : 0
  Behavior on opacity { NumberAnimation { duration: bar.shown ? Style.motion.enter : Style.motion.leave; easing.type: Easing.OutCubic } }
  Behavior on leftPadding { NumberAnimation { duration: Style.motion.quick; easing.type: Easing.OutCubic } }

  onPositionChanged: {
    linger.restart()
    if (pressed && size > 0) view.contentY = view.originY - view.topMargin + position * view.height / size
  }

  Timer { id: linger; interval: 700 }

  contentItem: Rectangle {
    radius: width / 2
    color: Util.alpha(Commons.Color.foreground, bar.held ? 0.6 : 0.4)
  }
}
