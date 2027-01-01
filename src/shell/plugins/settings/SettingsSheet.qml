import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A question or a detail over Settings' whole window. It has the keys while
// it is open, and gives them back to what had them. Its <content> scrolls in
// a window too low for it.
FocusScope {
  id: root

  property bool opened: false
  default property alias content: form.data
  signal canceled()

  property Item before: null

  visible: opened || shade.opacity > 0
  onOpenedChanged: {
    if (opened) {
      before = Window.activeFocusItem
      forceActiveFocus()
    } else if (before) before.forceActiveFocus()
  }
  Keys.onPressed: event => {
    if (event.key === Qt.Key_Escape) root.canceled()
    else if (!(event.modifiers & Qt.ControlModifier)) return
    event.accepted = true
  }

  component Motion: NumberAnimation {
    duration: root.opened ? Style.motion.pop : Style.motion.quick
    easing.type: Easing.OutCubic
  }

  Rectangle {
    id: shade
    anchors.fill: parent
    color: Util.alpha(Commons.Color.background, 0.7)
    opacity: root.opened ? 1 : 0
    Behavior on opacity { Motion {} }

    MouseArea {
      anchors.fill: parent
      onClicked: root.canceled()
      onWheel: wheel => { wheel.accepted = true }
    }

    BorderSurface {
      id: card
      anchors.centerIn: parent
      width: Math.min(parent.width - Style.space(32), Style.space(420))
      height: Math.min(parent.height - Style.space(32), form.implicitHeight + inset.top + inset.bottom)
      padding: Style.space(22)
      color: Commons.Color.background
      frame: Border.flat(Commons.Color.accent, Style.normalBorderWidth)
      radius: Style.cornerRadius
      scale: root.opened ? 1 : 0.96
      Behavior on scale { Motion {} }

      MouseArea { anchors.fill: parent }

      Flickable {
        anchors { fill: parent; leftMargin: card.inset.left; rightMargin: card.inset.right; topMargin: card.inset.top; bottomMargin: card.inset.bottom }
        contentHeight: form.implicitHeight
        interactive: contentHeight > height
        boundsBehavior: Flickable.StopAtBounds
        clip: interactive

        // What the keys go to is brought in sight, with a heading over it.
        readonly property Item focused: root.opened ? Window.activeFocusItem : null
        onFocusedChanged: {
          let at = focused
          while (at && at !== form) at = at.parent
          if (!at) return
          const gap = Style.space(32)
          const top = focused.mapToItem(form, 0, 0).y
          const lowest = Math.min(contentHeight, top + focused.height + gap) - height
          contentY = Math.max(0, Math.min(top - gap, Math.max(contentY, lowest)))
        }

        Column {
          id: form
          width: parent.width
          spacing: Style.space(12)
        }
      }
    }

    // On its way out it takes no second click.
    MouseArea {
      anchors.fill: parent
      visible: !root.opened
    }
  }
}
