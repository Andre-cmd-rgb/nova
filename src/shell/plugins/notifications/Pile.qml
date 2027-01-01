import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// An app's toasts: the newest, with the edges of the others under it and how
// many they are; under the pointer, the newest five of them, one below the
// other.
Item {
  id: pile

  required property var service
  required property var modelData
  required property string where
  // From one toast to the next.
  required property real gap

  readonly property var rows: modelData.rows
  readonly property bool spread: pointer.hovered && rows.length > 1
  readonly property int edges: spread ? 0 : Math.min(2, rows.length - 1)
  readonly property var shown: rows.slice(0, spread ? 5 : 1)
  readonly property real _step: Style.onPixel(Style.space(6), QsWindow.window?.devicePixelRatio || 1)

  implicitHeight: cards.height + edges * _step

  HoverHandler {
    id: pointer
  }

  Repeater {
    model: pile.edges

    BorderSurface {
      required property int index
      readonly property int depth: index + 1

      z: -depth
      x: depth * Style.space(8)
      y: cards.height + depth * pile._step - height
      width: pile.width - 2 * x
      height: Style.space(24)
      radius: Style.cornerRadius
      color: Commons.Color.notifications.background
      frame: Border.surfaceSpec("notifications", "border", Commons.Color.notifications.border, Style.surfaceBorderWidth)
    }
  }

  Column {
    id: cards
    width: pile.width
    spacing: pile.gap

    add: Transition {
      NumberAnimation { property: "opacity"; from: 0; duration: Style.motion.quick; easing.type: Easing.OutCubic }
    }

    Repeater {
      model: ScriptModel {
        values: pile.shown
        objectProp: "key"
      }

      // The card fades as it is swiped: the place it has fades it in.
      Item {
        id: place

        required property var modelData
        required property int index

        width: cards.width
        height: card.implicitHeight

        ToastCard {
          id: card
          anchors.fill: parent
          service: pile.service
          row: place.modelData
          where: pile.where
          behind: place.index === pile.shown.length - 1 ? pile.rows.length - pile.shown.length : 0
        }
      }
    }
  }
}
