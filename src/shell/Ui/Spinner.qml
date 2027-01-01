import QtQuick
import QtQuick.Shapes
import qs.Commons
import qs.Commons as Commons

// Work under way, when how long it takes is not known. It comes only once the
// work has taken 300 ms, so that what is quick does not flash. It turns only
// while it is seen, and stands still where motion is reduced.
Item {
  id: spinner

  property bool running: true
  property string name: "Working"
  property color ink: Commons.Color.foreground
  property real size: Style.font.iconLarge

  readonly property bool shown: running && patience.passed

  implicitWidth: size
  implicitHeight: size
  onRunningChanged: if (!running) patience.passed = false

  Accessible.role: Accessible.Indicator
  Accessible.name: name
  Accessible.ignored: !shown

  Timer {
    id: patience
    property bool passed: false
    interval: Style.motion.patience
    running: spinner.running && !passed
    onTriggered: passed = true
  }

  Shape {
    id: arc
    anchors.fill: parent
    preferredRendererType: Shape.CurveRenderer
    opacity: spinner.shown ? 1 : 0
    visible: opacity > 0
    Behavior on opacity { NumberAnimation { duration: Style.motion.quick } }

    ShapePath {
      strokeWidth: Math.max(1.5, spinner.size / 9)
      strokeColor: spinner.ink
      fillColor: "transparent"
      capStyle: ShapePath.RoundCap
      PathAngleArc {
        centerX: spinner.width / 2
        centerY: spinner.height / 2
        radiusX: (spinner.size - spinner.size / 9) / 2 - 0.5
        radiusY: radiusX
        startAngle: -90
        sweepAngle: 270
      }
    }

    RotationAnimator on rotation {
      running: arc.visible && !Style.motion.reduced && spinner.Window.window?.visible === true
      from: 0
      to: 360
      loops: Animation.Infinite
      duration: Style.motion.beat
    }
  }
}
