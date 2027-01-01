import QtQuick
import qs.Commons
import qs.Commons as Commons

// A line that shows a share: a download, or a level (the OSD's volume).
// Filled to <fraction>, 0 to 1, in the accent; a level sets <fill> to its ink,
// as a slider's is. While the share is not known (-1) a piece of the fill
// sweeps along the track, only while the line is seen; where motion is
// reduced it stands in the middle.
Item {
  id: line

  property real fraction: -1
  property color ink: Commons.Color.foreground
  property color fill: Commons.Color.accent
  // Off while what holds it is out of sight, so that it comes back showing
  // the new share at once.
  property bool slides: true

  // The share, not the width, slides: a line being resized keeps its fill.
  property real _shown: Math.max(0, Math.min(1, fraction))
  readonly property real _radius: Style.cornerRadius > 0 ? height / 2 : 0
  readonly property bool sweeping: fraction < 0 && visible && width > 0 && Window.window?.visible === true
  property real _sweep: 0
  readonly property real _piece: width * 0.3
  readonly property real _from: Style.motion.reduced ? (width - _piece) / 2 : -_piece + _sweep * (width + _piece)

  Behavior on _shown {
    enabled: line.slides
    NumberAnimation { duration: Style.motion.quick; easing.type: Easing.OutCubic }
  }

  NumberAnimation on _sweep {
    running: line.sweeping && !Style.motion.reduced
    from: 0
    to: 1
    loops: Animation.Infinite
    duration: Style.motion.beat
    easing.type: Easing.InOutQuad
  }

  implicitHeight: Style.spacing.trackHeight

  Accessible.role: Accessible.ProgressBar
  Accessible.name: fraction < 0 ? "Working" : Math.round(fraction * 100) + "%"

  Rectangle {
    anchors.fill: parent
    radius: line._radius
    color: Style.selectedFillFor(line.ink)
  }

  Rectangle {
    visible: line.fraction > 0
    width: line.width * line._shown
    height: line.height
    radius: line._radius
    color: line.fill
  }

  Rectangle {
    visible: line.sweeping && width > 0
    x: Math.max(0, line._from)
    width: Math.max(0, Math.min(line.width, line._from + line._piece) - x)
    height: line.height
    radius: line._radius
    color: line.fill
  }
}
