import QtQuick

// The bar's one tooltip: a widget asks for it as the pointer comes onto it
// (the widget says while it is there with its <pointedAt>), it shows once the
// pointer has rested, and goes with the pointer or with the widget. The bar
// the widget is on draws it (ScreenBar).
Item {
  id: tip

  property Item target: null
  property string text: ""
  property bool rested: false
  readonly property bool shown: pointed && rested
  readonly property bool pointed: !!target && target.visible && target.opacity > 0 && target.pointedAt === true

  visible: false

  function ask(widget, words) {
    rested = false
    target = words ? widget : null
    text = words || ""
  }

  function withdraw(widget) {
    if (widget === target) ask(null, "")
  }

  Timer {
    interval: 400
    running: tip.pointed && !tip.rested
    onTriggered: tip.rested = true
  }
}
