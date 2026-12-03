import QtQuick
import qs.Commons
import qs.Commons as Commons

// A line that shows a share: how far a download or an install is, or a
// level (the OSD's volume). The track, in <ink> as a slider's line is
// (LevelSlider), filled to <fraction>, 0 to 1, sliding to a new one. The fill
// is the accent, for work under way; a level one sets (the OSD's) is filled
// in <ink> itself, as a slider is, by setting <fill>. While the share is not
// known (-1: an app's download that has not said its size, an update asking
// for the password), a short piece of the fill sweeps along the track again
// and again, as macOS's indeterminate bar does. That is one animation, and
// it runs only while the line is seen: not while it, or what holds it, is
// hidden, nor while its window is. Every such line in the shell is this one:
// one thickness, round ends where the theme rounds its corners.
Item {
  id: line

  property real fraction: -1
  // What the line is drawn on decides its track: the window's foreground,
  // or a card's text (a pill, a notification).
  property color ink: Commons.Color.foreground
  property color fill: Commons.Color.accent
  // Whether a new fraction slides in: not while what holds it is out of
  // sight, so that it comes back showing the new one at once.
  property bool slides: true

  // The share drawn, sliding to <fraction>. The fill's width is the line's
  // times it, so a line being resized (Settings' window widened) keeps its
  // fill with it at once; only a new share slides.
  property real _shown: Math.max(0, Math.min(1, fraction))
  readonly property real _radius: Style.cornerRadius > 0 ? height / 2 : 0

  Behavior on _shown {
    enabled: line.slides
    NumberAnimation { duration: Style.motion.quick; easing.type: Easing.OutCubic }
  }

  // Whether the piece sweeps: the share not known, and the line seen.
  readonly property bool sweeping: fraction < 0 && visible && width > 0
    && Window.window !== null && Window.window.visible
  // How far the piece has gone, 0 to 1: in from the left, out at the right.
  property real _sweep: 0
  readonly property real _piece: width * 0.3
  readonly property real _from: -_piece + _sweep * (width + _piece)

  NumberAnimation on _sweep {
    running: line.sweeping
    from: 0
    to: 1
    loops: Animation.Infinite
    duration: Style.motion.beat
    easing.type: Easing.InOutQuad
  }

  implicitHeight: Style.spacing.trackHeight

  Rectangle {
    anchors.fill: parent
    radius: line._radius
    color: Style.selectedFillFor(line.ink, Commons.Color.accent)
  }

  Rectangle {
    visible: line.fraction > 0
    width: line.width * line._shown
    height: line.height
    radius: line._radius
    color: line.fill
  }

  // The piece, cut to the track at either end.
  Rectangle {
    visible: line.sweeping && width > 0
    x: Math.max(0, line._from)
    width: Math.max(0, Math.min(line.width, line._from + line._piece) - x)
    height: line.height
    radius: line._radius
    color: line.fill
  }
}
