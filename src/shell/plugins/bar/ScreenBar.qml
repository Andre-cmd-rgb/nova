import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Ui

// One screen's bar: its window along the top, the tooltip that pops out of
// it, and the shade under a see-through one.
Scope {
  id: screenBar

  required property var modelData
  required property Item bar

  // For tests/qml/bar-tooltip-test.qml.
  readonly property alias tipWindow: bubbleWindow
  readonly property alias tipCard: bubble

  component TopWindow: PanelWindow {
    screen: screenBar.modelData
    surfaceFormat.opaque: false
    anchors.top: true
    anchors.left: true
    anchors.right: true
  }

  TopWindow {
    id: strip

    // Up, and not sideways, so that no edge of the screen is beside its buttons.
    contentItem.y: -Style.nudge
    implicitHeight: screenBar.bar.thickness
    visible: screenBar.bar.shown && !remap.remapping
    color: screenBar.bar.transparent ? "transparent" : screenBar.bar.background
    exclusionMode: screenBar.bar.tucked ? ExclusionMode.Ignore : ExclusionMode.Auto
    // A tucked bar is out while the keys are on it.
    margins.top: screenBar.bar.tucked && !screenBar.bar.inWindow(screenBar.bar.keys.lit, strip) ? -implicitHeight : 0
    WlrLayershell.namespace: "nova-bar"
    WlrLayershell.layer: WlrLayer.Top

    Remap {
      id: remap
      window: strip
    }

    Sections {
      anchors.fill: parent
      bar: screenBar.bar
      screenName: screenBar.modelData?.name ?? ""
    }

    PopupWindow {
      id: bubbleWindow

      contentItem { x: Style.nudge; y: Style.nudge }
      readonly property Tip tip: screenBar.bar.tip
      readonly property Item widget: screenBar.bar.inWindow(tip.target, strip) ? tip.target : null

      visible: tip.shown && widget !== null && !screenBar.bar.popup
      color: "transparent"
      implicitWidth: Math.ceil(bubble.implicitWidth)
      implicitHeight: Math.ceil(bubble.implicitHeight)

      // Under the middle of the widget, slid along to stay on the screen.
      anchor {
        id: bubbleAnchor
        window: strip
        adjustment: PopupAdjustment.Slide
        edges: Edges.Top | Edges.Left
        gravity: Edges.Bottom | Edges.Right
        rect.width: 1
        rect.height: 1

        onAnchoring: {
          const widget = bubbleWindow.widget
          if (!widget) return
          const at = strip.contentItem.mapFromItem(widget, (widget.width - bubbleWindow.implicitWidth) / 2, 0)
          bubbleAnchor.rect.x = Math.round(at.x)
          bubbleAnchor.rect.y = strip.height + Style.space(4)
        }
      }

      ToolTipFace {
        id: bubble
        // A long window's title is cut at half the screen.
        text: bubbleWindow.tip.text.split("\n").map(line => measure.elidedText(line, Qt.ElideRight, strip.width / 2)).join("\n")
        fontFamily: screenBar.bar.fontFamily
        horizontalAlignment: Text.AlignHCenter
      }

      FontMetrics {
        id: measure
        font.family: screenBar.bar.fontFamily
        font.pixelSize: Style.font.bodySmall
      }
    }
  }

  // The shade behind a see-through bar's text, where the background needs
  // one: strongest at the screen's edge and gone at twice the bar's depth. It
  // is a window of its own under the windows, as drawn in the bar's it would
  // end in a line.
  TopWindow {
    id: shade

    readonly property color colour: screenBar.bar.shadeColour
    readonly property real strength: screenBar.bar.shadeStrength

    function at(share) {
      return Qt.rgba(colour.r, colour.g, colour.b, strength * share)
    }

    implicitHeight: screenBar.bar.thickness * 2
    visible: shadeDrawing.mapped
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "nova-bar-shade"
    WlrLayershell.layer: WlrLayer.Bottom
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    mask: Region {}

    // Drawn again only when it changes: each frame of a layer under the
    // windows has Hyprland blur them again.
    DrawOnChange {
      id: shadeDrawing
      window: shade
      shown: shade.strength > 0 && screenBar.bar.shown && !screenBar.bar.tucked && !remap.remapping
      content: [shade.colour, shade.strength]
    }

    // It falls away faster past the bar than under it, where the text is
    // (AT_THE_TEXT in src/theme/src/bar.rs is its strength there).
    Rectangle {
      anchors.fill: parent
      gradient: Gradient {
        GradientStop { position: 0; color: shade.at(1) }
        GradientStop { position: 0.5; color: shade.at(0.55) }
        GradientStop { position: 1; color: shade.at(0) }
      }
    }
  }
}
