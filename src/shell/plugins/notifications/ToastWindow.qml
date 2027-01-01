import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons

// One screen's toasts, at its top right below the bar. The window covers the
// screen and keeps its size, so that the compositor never stretches an old
// frame as they come and go; the pointer meets it only over the toasts, but
// while a reply is written: a window below that it came upon would take the
// keyboard from the reply.
PanelWindow {
  id: window
  contentItem { x: Style.nudge; y: Style.nudge }

  required property var service
  // Its screen's name: once that is unplugged, <screen> is another.
  required property string where

  readonly property var bar: service.shell ? service.shell.bar : null
  readonly property int top: (!bar ? Style.bar.sizeHorizontal : bar.tucked ? 0 : bar.thickness) + Style.gapsOut
  readonly property bool answering: service.replying !== "" && service.replyIn !== "list"
  readonly property bool typing: answering && service.replyIn === where
  property bool settled: false
  readonly property bool any: service.piles.length > 0
  // Whether the pointer is on a toast.
  readonly property bool pointed: pointer.hovered && visible
  // Drawn since it was last shown. The first toast comes in from there on: as
  // it is listed, its window has yet to be on the screen.
  property bool framed: false

  visible: false
  color: "transparent"
  exclusionMode: ExclusionMode.Ignore
  anchors { top: true; bottom: true; left: true; right: true }
  mask: Region {
    x: window.answering ? 0 : area.x
    y: window.answering ? 0 : area.y
    width: window.answering ? window.width : area.width
    height: window.answering ? window.height : area.height
  }

  WlrLayershell.namespace: "nova-notifications"
  WlrLayershell.layer: WlrLayer.Overlay
  // Exclusive for a moment, as PanelSurface's: it takes the keyboard, and
  // OnDemand lets a click elsewhere have it back.
  WlrLayershell.keyboardFocus: !typing ? WlrKeyboardFocus.None : settled ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.Exclusive

  onTypingChanged: settled = false

  Timer {
    interval: 75
    running: window.typing && !window.settled
    onTriggered: window.settled = true
  }

  // The last toast is seen out.
  onAnyChanged: {
    if (any) visible = true
    else leaving.restart()
  }
  Component.onCompleted: visible = any

  onVisibleChanged: if (!visible) framed = false
  Connections {
    target: window.framed ? null : area.Window.window
    function onFrameSwapped() { if (window.visible) window.framed = true }
  }

  Timer {
    id: leaving
    interval: Style.motion.pop
    onTriggered: window.visible = window.any
  }

  MouseArea {
    anchors.fill: parent
    enabled: window.answering
    acceptedButtons: Qt.AllButtons
    onPressed: window.service.replying = ""
  }

  // As large as the toasts are together. On whole pixels of the screen, or they
  // would be smeared at 125% and 150%.
  Item {
    id: area
    x: Style.onPixel(window.width - width - Style.gapsOut, window.devicePixelRatio)
    y: Style.onPixel(window.top, window.devicePixelRatio)
    width: Style.onPixel(Math.min(Style.spacing.panelWidth, window.width - 2 * Style.gapsOut), window.devicePixelRatio)
    height: Math.min(toasts.height, toasts.contentHeight)

    HoverHandler {
      id: pointer
    }

    ListView {
      id: toasts
      width: parent.width
      height: window.height - window.top - Style.gapsOut
      spacing: Style.onPixel(Style.space(8), window.devicePixelRatio)
      interactive: false
      currentIndex: -1
      opacity: window.framed ? 1 : 0
      transform: Translate {
        x: window.framed ? 0 : Style.space(48)
        Behavior on x { NumberAnimation { duration: Style.motion.enter; easing.type: Easing.OutCubic } }
      }
      Behavior on opacity { NumberAnimation { duration: Style.motion.enter; easing.type: Easing.OutCubic } }

      model: ScriptModel {
        values: window.service.piles
        objectProp: "key"
      }

      delegate: Pile {
        width: ListView.view.width
        service: window.service
        where: window.where
        gap: toasts.spacing
      }

      add: Transition {
        enabled: window.framed
        NumberAnimation { property: "x"; from: Style.space(48); to: 0; duration: Style.motion.pop; easing.type: Easing.OutCubic }
        NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Style.motion.pop; easing.type: Easing.OutCubic }
      }
      remove: Transition {
        NumberAnimation { property: "x"; to: Style.space(48); duration: Style.motion.leave; easing.type: Easing.OutCubic }
        NumberAnimation { property: "opacity"; to: 0; duration: Style.motion.leave; easing.type: Easing.OutCubic }
      }
      // An arrival cut short by the next one still ends in its place.
      displaced: Transition {
        NumberAnimation { properties: "x"; to: 0; duration: Style.motion.quick; easing.type: Easing.OutCubic }
        NumberAnimation { properties: "y"; duration: Style.motion.pop; easing.type: Easing.OutCubic }
        NumberAnimation { property: "opacity"; to: 1; duration: Style.motion.quick; easing.type: Easing.OutCubic }
      }
      move: displaced
    }
  }
}
