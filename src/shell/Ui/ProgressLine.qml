import QtQuick
import qs.Commons
import qs.Commons as Commons

// A line that shows a share: how far a download or an install is, or a
// level (the OSD's volume). The track, in <ink> as a slider's line is
// (LevelSlider), filled in the accent to <fraction>, 0 to 1, sliding to a new
// one; while that is not known (-1: the password asked for, an app
// building), a short piece of it going to and fro. Every such line in the
// shell is this one: one thickness, round ends where the theme rounds its
// corners.
Item {
  id: line

  property real fraction: -1
  // What the line is drawn on decides its track: the window's foreground,
  // or a card's text (a pill, a notification).
  property color ink: Commons.Color.foreground
  // Whether a new fraction slides in: not while what holds it is out of
  // sight, so that it comes back showing the new one at once.
  property bool slides: true

  readonly property real _radius: Style.cornerRadius > 0 ? height / 2 : 0

  implicitHeight: Style.spacing.trackHeight

  Rectangle {
    anchors.fill: parent
    radius: line._radius
    color: Style.selectedFillFor(line.ink, Commons.Color.accent)
  }

  Rectangle {
    visible: line.fraction > 0
    width: line.width * Math.min(1, line.fraction)
    height: line.height
    radius: line._radius
    color: Commons.Color.accent
    Behavior on width {
      enabled: line.slides
      NumberAnimation { duration: Style.motion.quick; easing.type: Easing.OutCubic }
    }
  }

  Rectangle {
    id: piece
    visible: line.fraction < 0
    width: line.width / 4
    height: line.height
    radius: line._radius
    color: Commons.Color.accent
    opacity: 0.7

    SequentialAnimation on x {
      running: piece.visible && line.visible && line.width > 0
      loops: Animation.Infinite
      NumberAnimation { from: 0; to: line.width - piece.width; duration: Style.motion.beat; easing.type: Easing.InOutQuad }
      NumberAnimation { from: line.width - piece.width; to: 0; duration: Style.motion.beat; easing.type: Easing.InOutQuad }
    }
  }
}
