import QtQuick
import qs.Commons
import qs.Commons as Commons

// A level set by hand, from <from> to <to>: a volume, a brightness. Pressing
// on the line or dragging sends dragged(), letting go letGo(); a notch of the
// wheel, or as much of a swipe, an arrow key, Page Up and Down, Home and End
// send both at once.
// <whole> rounds to whole numbers. <notches> above 1 marks that many places.
//
// The knob shows <knobAt>: <value>, or where the hand left it, until <value>
// catches up; after three seconds without it the change was refused, and the
// knob goes back.
Item {
  id: level

  property QtObject bar: null
  property string name: Util.nameAbove(level)
  property real value: 0
  property real from: 0
  property real to: 1
  property real wheelStep: 0.05
  property bool whole: false
  property int notches: 0
  // What it sets is muted: it can still be moved.
  property bool quiet: false

  readonly property bool held: hand.pressed
  readonly property real knobAt: _placed ?? value

  signal dragged(real at)
  signal letGo(real at)

  property var _placed: null
  property bool _byPointer: false
  property real _wheelLeft: 0

  // On a bar's panel, the card's colours; in a window, the window's, or those
  // of the Section it is in, as the knob is ringed in what it is drawn on.
  readonly property color _ink: bar ? Commons.Color.popups.text : Commons.Color.foreground
  property Item _group: null
  readonly property color _paper: bar ? Commons.Color.popups.background
    : _group?.groupRows ? _group.groupPaper : Commons.Color.background
  Component.onCompleted: {
    for (let above = parent; above && !_group; above = above.parent)
      if (above.groupPaper !== undefined) _group = above
  }

  readonly property int _knob: Style.space(16)
  readonly property real _share: to > from ? Math.min(1, Math.max(0, (knobAt - from) / (to - from))) : 0

  function _drag(at) {
    const clamped = Math.min(to, Math.max(from, at))
    _placed = whole ? Math.round(clamped) : clamped
    dragged(_placed)
  }

  function _release() {
    letGo(knobAt)
    waiting.restart()
  }

  function _step(by) {
    _drag(knobAt + by)
    _release()
  }

  function _turn(delta) {
    const turn = Util.wheelSteps(_wheelLeft, delta)
    _wheelLeft = turn.remainder
    if (turn.steps !== 0) _step(turn.steps * wheelStep)
  }

  function _under(x) {
    return from + (x - _knob / 2) / (width - _knob) * (to - from)
  }

  implicitWidth: Style.space(200)
  implicitHeight: Style.space(24)
  activeFocusOnTab: !bar
  opacity: enabled && !quiet ? 1 : Style.disabledOpacity
  // Dimmed as one: the line would show through the knob.
  layer.enabled: opacity < 1
  onActiveFocusChanged: if (!activeFocus) _byPointer = false

  onValueChanged: {
    if (held) return
    waiting.stop()
    _placed = null
  }

  Accessible.role: Accessible.Slider
  Accessible.name: name
  Accessible.focusable: !bar
  Accessible.onIncreaseAction: _step(wheelStep)
  Accessible.onDecreaseAction: _step(-wheelStep)

  Keys.onPressed: event => {
    _byPointer = false
    switch (event.key) {
    case Qt.Key_Left: case Qt.Key_Down: _step(-wheelStep); break
    case Qt.Key_Right: case Qt.Key_Up: _step(wheelStep); break
    case Qt.Key_PageDown: _step(-4 * wheelStep); break
    case Qt.Key_PageUp: _step(4 * wheelStep); break
    case Qt.Key_Home: _step(from - to); break
    case Qt.Key_End: _step(to - from); break
    default: return
    }
    event.accepted = true
  }

  Timer {
    id: waiting
    interval: 3000
    onTriggered: if (!level.held) level._placed = null
  }

  Rectangle {
    id: line
    anchors.verticalCenter: parent.verticalCenter
    width: parent.width
    height: Style.spacing.trackHeight
    radius: height / 2
    color: Style.selectedFillFor(level._ink)

    Rectangle {
      width: knob.x + knob.width / 2
      height: parent.height
      radius: parent.radius
      color: level._ink
    }

    Repeater {
      model: level.notches > 1 ? level.notches : 0

      Rectangle {
        required property int index
        width: Style.spacing.xxs
        height: line.height + Style.spacing.xs
        anchors.verticalCenter: parent.verticalCenter
        x: (level.width - level._knob) * index / (level.notches - 1) + (level._knob - width) / 2
        color: level._paper
      }
    }
  }

  Rectangle {
    id: knob
    width: level._knob
    height: width
    radius: width / 2
    anchors.verticalCenter: parent.verticalCenter
    x: (level.width - width) * level._share
    color: level._ink
    border.width: Style.focusBorderWidth
    border.color: level._paper
    scale: hand.containsMouse || level.held ? 1.15 : 1

    Rectangle {
      anchors.fill: parent
      anchors.margins: -Style.spacing.xxs
      visible: level.activeFocus && !level._byPointer
      radius: width / 2
      color: "transparent"
      border.width: Style.focusBorderWidth
      border.color: Commons.Color.accent
    }

    Behavior on x {
      enabled: !level.held
      NumberAnimation { duration: Style.motion.quick; easing.type: Easing.OutCubic }
    }
    Behavior on scale { NumberAnimation { duration: Style.motion.quick; easing.type: Easing.OutCubic } }
  }

  // The left button alone: audio mutes on a right click. A drag that drifts
  // stays here, or a Flickable round it would leave the knob without its
  // release.
  MouseArea {
    id: hand
    anchors.fill: parent
    hoverEnabled: true
    preventStealing: true
    cursorShape: Qt.PointingHandCursor

    onPressed: mouse => {
      if (!level.bar) {
        level._byPointer = true
        level.forceActiveFocus()
      }
      level._drag(level._under(mouse.x))
    }
    onPositionChanged: mouse => { if (pressed) level._drag(level._under(mouse.x)) }
    onReleased: level._release()
    onCanceled: level._release()
    onWheel: wheel => level._turn(wheel.angleDelta.y)
  }
}
