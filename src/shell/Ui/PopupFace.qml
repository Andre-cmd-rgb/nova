import QtQuick
import qs.Commons
import qs.Commons as Commons

// The card BarPopup and PanelSurface show, in the popups' colours. It grows
// out from the bar's side with <shown>, and goes faster. PanelSurface also
// fades the content alone, while another panel takes its place
// (<contentShown>, <contentFades>).
BorderSurface {
  id: face

  property color edgeColor: Commons.Color.popups.border
  property bool shown: false
  property bool fades: true
  property bool contentShown: true
  property bool contentFades: false

  readonly property real verticalInset: inset.top + inset.bottom
  readonly property int _moves: !fades ? 0 : shown ? Style.motion.enter : Style.motion.leave

  default property alias content: inner.children

  padding: Style.spacing.popupPadding
  radius: Style.cornerRadius
  color: Commons.Color.popups.background
  frame: Border.popupSpec(edgeColor, Style.surfaceBorderWidth)
  opacity: shown ? 1 : 0
  scale: shown ? 1 : 0.97
  transformOrigin: Item.Top

  Behavior on opacity { NumberAnimation { duration: face._moves; easing.type: Easing.OutCubic } }
  Behavior on scale { NumberAnimation { duration: face._moves; easing.type: Easing.OutCubic } }

  Item {
    id: inner
    anchors.fill: parent
    anchors.topMargin: face.inset.top
    anchors.rightMargin: face.inset.right
    anchors.bottomMargin: face.inset.bottom
    anchors.leftMargin: face.inset.left
    opacity: face.contentShown ? 1 : 0

    Behavior on opacity {
      enabled: face.contentFades
      NumberAnimation { duration: Style.motion.quick; easing.type: Easing.OutCubic }
    }
  }
}
