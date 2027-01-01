import QtQuick
import qs.Commons
import qs.Commons as Commons

// What lights a row of a panel that the keyboard and the pointer both move
// to: the panel keeps one cursor for the two, so that one row at most is lit.
// The <current> one (the network in use) keeps a fill of its own.
ControlFace {
  property bool hasCursor: false
  property bool current: false
  property color foreground: Commons.Color.foreground
  property color fill: Style.hoverFillFor(foreground)
  property color currentFill: Style.selectedFillFor(foreground)

  tint: foreground
  edgeState: hasCursor ? "hover-cursor" : ""
  restColor: current ? currentFill : hasCursor ? fill : "transparent"
  fade: Style.motion.follow
}
