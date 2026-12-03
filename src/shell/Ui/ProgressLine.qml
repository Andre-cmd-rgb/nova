import QtQuick
import qs.Commons
import qs.Commons as Commons

// A line that shows a share: how far a download or an install is, or a
// level (the OSD's volume). The track, in <ink> as a slider's line is
// (LevelSlider), filled to <fraction>, 0 to 1, sliding to a new one. The fill
// is the accent, for work under way; a level one sets (the OSD's) is filled
// in <ink> itself, as a slider is, by setting <fill>. While that is not known (-1: the password asked for, an app
// building) the track stands empty and still: the words beside it say what
// is going on, and nothing is drawn over and over while it waits. Every such
// line in the shell is this one: one thickness, round ends where the theme
// rounds its corners.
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
}
