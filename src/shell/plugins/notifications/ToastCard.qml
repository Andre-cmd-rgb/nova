import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Notes.js" as Notes

// A toast. A click does what it is for; a right or a middle click, the cross
// under the pointer, or a swipe to either side, by the pointer, a finger or
// two on the touchpad, dismisses it.
BorderSurface {
  id: card

  required property var service
  required property var row
  required property string where
  // How many more wait behind it.
  property int behind: 0

  // How far it has been swiped.
  property real swiped: 0

  function dismiss() {
    service.dismiss(row.key)
  }

  // Let go of at <speed>, in px a second: on its way out, or back.
  function settle(speed) {
    const far = Math.abs(swiped) / width
    const out = far > 0.3 || far > 0.1 && Math.abs(speed) > 800 && speed * swiped > 0
    slide.to = out ? Math.sign(swiped) * width : 0
    slide.restart()
  }

  implicitHeight: sharp(note.implicitHeight + inset.top + inset.bottom)
  padX: Style.space(12)
  padY: note.slight ? Style.space(8) : Style.space(12)
  radius: Style.cornerRadius
  color: Commons.Color.notifications.background
  frame: Border.surfaceSpec("notifications", "border", Commons.Color.notifications.border, Style.surfaceBorderWidth)
  opacity: 1 - Math.min(1, Math.abs(swiped) / Math.max(1, width))
  transform: Translate { x: card.swiped }

  Accessible.role: Accessible.AlertMessage
  Accessible.name: (row.summary || row.app) + (note.said.plain ? ". " + note.said.plain : "")

  NumberAnimation {
    id: slide
    target: card
    property: "swiped"
    duration: Style.motion.quick
    easing.type: Easing.OutCubic
    onFinished: if (to !== 0) card.dismiss()
  }

  HoverHandler {
    id: pointer
  }

  MouseArea {
    anchors.fill: parent
    cursorShape: Qt.PointingHandCursor
    acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
    onClicked: mouse => mouse.button === Qt.LeftButton ? card.service.invoke(card.row.key) : card.dismiss()
    // Two fingers across the touchpad; a mouse's wheel has no pixels.
    onWheel: wheel => {
      const along = wheel.pixelDelta.x
      const over = wheel.phase === Qt.ScrollEnd
      if (!over && Math.abs(along) <= Math.abs(wheel.pixelDelta.y)) return
      slide.stop()
      card.swiped += along * 2
      lifted.restart()
      if (over) lifted.triggered()
    }
  }

  // Without a word of the fingers lifting, no movement for this long is one.
  Timer {
    id: lifted
    interval: 120
    onTriggered: {
      stop()
      if (card.swiped !== 0 && !slide.running) card.settle(0)
    }
  }

  DragHandler {
    target: null
    enabled: !note.replying
    yAxis.enabled: false
    onActiveTranslationChanged: if (active) card.swiped = activeTranslation.x
    onActiveChanged: active ? slide.stop() : card.settle(centroid.velocity.x)
  }

  Note {
    id: note
    x: card.inset.left
    y: card.inset.top
    width: card.width - card.inset.left - card.inset.right
    service: card.service
    row: card.row
    where: card.where
    ink: Commons.Color.notifications.text
    paper: Commons.Color.notifications.background
    most: pointer.hovered ? 12 : 3
    corner: card.behind > 0 ? "+" + card.behind : ""
    closable: pointer.hovered
    onDismissed: card.dismiss()
  }
}
