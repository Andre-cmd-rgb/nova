import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons
import "BarModel.js" as BarModel

// One bar's three sections: the left one from its start, the right one to
// its end, and the centre with its anchor widget, the clock, in the exact
// middle. What is more than the screen has room for is fitted by
// BarModel.fit. A widget dragged along the bar lands where the line shows; let
// go off the bar, it stays where it was.
Item {
  id: root

  required property Item bar
  property string screenName: ""

  readonly property int edge: bar.edge
  readonly property var slots: bar.slots.filter(slot => slot.sections === root)
  readonly property var fitted: {
    const sizes = name => bar.layout[name].map(item => {
      const slot = slots.find(slot => slot.key === item.key)
      return { key: item.key, width: slot?.wants ?? 0, least: slot?.least ?? 0, vital: slot?.vital === true }
    })
    return BarModel.fit(width, edge, sizes("left"), sizes("center"), sizes("right"),
      bar.layout.center.findIndex(item => item.entry.id === bar.anchor))
  }

  // --------------------------------------------------- the pointer

  // Under the widgets: a press where there is none.
  MouseArea {
    anchors.fill: parent
    acceptedButtons: Qt.AllButtons
    onPressed: root.bar.pressed(null)
  }

  component Corner: MouseArea {
    function button() {
      return root.bar.buttonAt(root.QsWindow.window, x, 0)
    }

    width: root.edge
    height: root.height
    hoverEnabled: true
    acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
    cursorShape: containsMouse && button() ? Qt.PointingHandCursor : Qt.ArrowCursor
    onClicked: mouse => button()?.click(mouse.button)
    onWheel: wheel => button()?.scrolled(wheel.angleDelta.y)
  }

  Corner {}
  Corner { anchors.right: parent.right }

  // ------------------------------------------------- moving a widget

  readonly property bool movable: !!bar.shell?.registry
  property Item dragged: null
  // The widget it would land beside, and on which side of it.
  property Item beside: null
  property bool after: false

  function take(slot) {
    bar.tip.withdraw(bar.tip.target)
    dragged = slot
  }

  function follow(point) {
    const at = mapFromItem(null, point.x, point.y)
    const places = slots.filter(slot => slot !== dragged && slot.drawn)
      .map(slot => ({ slot: slot, x: slot.mapToItem(root, 0, 0).x, width: slot.width }))
    const place = contains(at) ? BarModel.dropPlace(places, at.x) : null
    beside = place ? place.slot : null
    after = !!place && place.after
  }

  function drop(slot) {
    const place = beside && BarModel.moved(bar.config?.layout, slot.key, beside.key, after)
    beside = null
    dragged = null
    // Once the pointer is done with the slot, which may go with the move.
    if (place) Qt.callLater((registry, id) => registry.move(id, place), bar.shell.registry, slot.widgetId)
  }

  Rectangle {
    visible: root.beside !== null
    x: root.beside ? Math.round(root.beside.mapToItem(root, root.after ? root.beside.width : 0, 0).x - width / 2) : 0
    y: Style.space(4)
    z: 1
    width: Style.space(2)
    height: root.height - 2 * y
    radius: width / 2
    color: Commons.Color.accent
  }

  // ------------------------------------------------------ the sections

  component Run: Row {
    id: run

    required property string section

    anchors.verticalCenter: parent.verticalCenter
    z: root.dragged?.section === section ? 1 : 0

    Repeater {
      model: ScriptModel { values: root.bar.layout[run.section].map(item => item.key) }

      WidgetSlot {
        required property string modelData

        bar: root.bar
        sections: root
        section: run.section
        key: modelData
      }
    }
  }

  Run {
    section: "left"
    x: root.edge
  }

  Run {
    id: centre
    section: "center"
    x: root.fitted.x

    HoverHandler {
      // A bar unmapped under the pointer hears no leave.
      enabled: root.visible
      onHoveredChanged: {
        if (hovered) root.bar.pointedCentre = centre
        else if (root.bar.pointedCentre === centre) root.bar.pointedCentre = null
      }
    }
  }

  Run {
    section: "right"
    anchors.right: parent.right
    anchors.rightMargin: root.edge
  }
}
