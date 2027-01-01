import QtQuick
import qs.Commons

// A fade at the top or the bottom of <flickable>, where its rows go on past that
// edge: as strong as how far they do, up to its own height.
Rectangle {
  id: fade

  required property Flickable flickable
  required property color paper
  property bool atTop: false

  readonly property real past: flickable.contentHeight <= flickable.height ? 0
    : atTop ? flickable.contentY - flickable.originY : flickable.originY + flickable.contentHeight - flickable.height - flickable.contentY

  x: flickable.x
  y: flickable.y + (atTop ? 0 : flickable.height - height)
  width: flickable.width
  height: Math.min(Style.space(28), flickable.height / 2)
  opacity: Math.max(0, Math.min(1, past / height))
  visible: opacity > 0
  gradient: Gradient {
    GradientStop { position: 0; color: Util.alpha(fade.paper, fade.atTop ? 1 : 0) }
    GradientStop { position: 1; color: Util.alpha(fade.paper, fade.atTop ? 0 : 1) }
  }
}
