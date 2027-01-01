import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A few short choices as buttons of one width, side by side as far as their
// words fit: <choices>, each { text, icon }. One stop of the cursor, <place>,
// which left and right move along (<at>).
Grid {
  id: grid

  required property QuickMenu menu
  property string place: ""
  property var choices: []
  property int chosen: -1
  property int at: 0

  signal picked(int index)

  readonly property bool here: menu.cursor.on(place)
  readonly property int across: Math.max(1, Math.min(choices.length, Math.floor((width + spacing) / (widest + spacing))))
  // What the widest of them needs for its words: a button's own width is
  // rounded up, by less than a step of the grid.
  property real widest: 1

  function measure() {
    widest = Math.max(1, ...Array.from(children).map(button => (button.implicitWidth || 0) - Style.spacing.xs))
  }

  // Until it is pointed at, it waits on the one chosen.
  function start() {
    at = Math.max(0, chosen)
  }

  function step(dx) {
    at = Math.max(0, Math.min(choices.length - 1, at + dx))
  }

  width: parent ? parent.width : implicitWidth
  columns: across
  spacing: Style.space(6)
  onHereChanged: if (here) menu.reveal(grid)
  onChosenChanged: if (!here) start()

  Repeater {
    id: made
    model: grid.choices

    Button {
      required property var modelData
      required property int index

      // Whole pixels, and the last one ends where the grid does.
      width: {
        const cell = (grid.width + grid.spacing) / grid.across, column = index % grid.across
        return Math.round((column + 1) * cell) - Math.round(column * cell) - grid.spacing
      }
      text: modelData.text
      iconText: modelData.icon || ""
      iconSize: Style.font.title
      fontSize: Style.font.bodySmall
      foreground: Commons.Color.popups.text
      padX: Style.space(6)
      bordered: true
      selected: index === grid.chosen
      hasCursor: grid.here && index === grid.at
      onImplicitWidthChanged: grid.measure()
      Component.onCompleted: grid.measure()
      onClicked: grid.picked(index)
      onHovered: on => {
        if (!on) return
        grid.at = index
        grid.menu.cursor.point(grid.place)
      }

      Accessible.role: Accessible.RadioButton
      Accessible.name: modelData.text
      Accessible.onPressAction: grid.picked(index)
    }
  }
}
