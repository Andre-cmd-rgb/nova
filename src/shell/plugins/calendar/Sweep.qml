import QtQuick
import "Model.js" as Model

// A day with nothing under the pointer: a drag over it and the days beside it
// makes an event on all of them, a double click one on it alone. <grid> says
// which day is where (dayAt) and shows the days swept over (swept).
MouseArea {
  id: sweep

  required property var grid
  required property real day

  preventStealing: true
  onPressed: grid.calendar.focusKeys()
  onPositionChanged: function (mouse) {
    var at = mapToItem(grid, mouse.x, mouse.y)
    var to = grid.dayAt(at.x, at.y)
    if (to !== day || grid.swept) grid.swept = [Math.min(day, to), Math.max(day, to)]
  }
  onReleased: {
    var days = grid.swept
    grid.swept = null
    if (days) grid.calendar.newEvent(days[0], Model.addDays(days[1], 1), true)
  }
  onCanceled: grid.swept = null
  onDoubleClicked: grid.calendar.newEvent(day, Model.addDays(day, 1), true)
}
