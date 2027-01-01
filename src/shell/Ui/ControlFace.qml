import QtQuick
import qs.Commons
import qs.Commons as Commons

// A control's face in one of its states ("normal", "hover-cursor", "focus",
// "selected", "pressed"; Style and Border say how each looks): <fillState>
// for its fill, "" for <restColor>, and <edgeState> for its border, "" for
// none. Both come from <tint>, the control's ink.
BorderSurface {
  id: face

  property string fillState: ""
  property string edgeState: ""
  property color restColor: "transparent"
  property color tint: Commons.Color.foreground
  property int fade: 0

  color: fillState === "" ? restColor : Style.fill(fillState, tint)
  frame: Border.controlSpec(edgeState, tint)
  radius: Style.cornerRadius

  Behavior on color {
    enabled: face.fade > 0
    ColorAnimation { duration: face.fade }
  }
}
