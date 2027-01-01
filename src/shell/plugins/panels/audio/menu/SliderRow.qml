import QtQuick
import qs.Commons
import qs.Ui

// A level in a quick menu: a slider, lit as a whole by the cursor. A right
// click is for its owner (a volume's mutes).
Stop {
  id: row

  property string label: ""
  property alias from: slider.from
  property alias to: slider.to
  property alias value: slider.value
  property alias whole: slider.whole
  property alias wheelStep: slider.wheelStep
  property alias notches: slider.notches
  property bool quiet: false
  readonly property alias held: slider.held
  readonly property alias knobAt: slider.knobAt

  signal dragged(real value)
  signal letGo(real value)
  signal rightClicked()

  implicitHeight: slider.implicitHeight + Style.space(8)

  LevelSlider {
    id: slider
    anchors { fill: parent; leftMargin: Style.space(6); rightMargin: Style.space(6) }
    bar: row.menu.bar
    opacity: row.quiet ? 0.5 : 1
    onDragged: at => row.dragged(at)
    onLetGo: at => row.letGo(at)

    Accessible.role: Accessible.Slider
    Accessible.name: row.label
    Accessible.focused: row.hasCursor
  }

  TapHandler {
    acceptedButtons: Qt.RightButton
    gesturePolicy: TapHandler.ReleaseWithinBounds
    onTapped: row.rightClicked()
  }
}
