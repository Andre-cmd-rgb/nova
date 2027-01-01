import QtQuick
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

// A timed event in the week's hours, beside the ones it overlaps. Its bottom
// edge, where it ends on this day, makes it longer or shorter, a quarter of
// an hour at a time.
Mark {
  id: box

  // { occ, top, bottom, column, columns }, as Model.dayLayout lays it out.
  required property var modelData
  required property int hourHeight
  required property real columnWidth

  // Its end, in minutes, while the bottom edge is dragged.
  property int stretch: -1
  readonly property int bottomMinutes: stretch >= 0 ? stretch : modelData.bottom
  readonly property int lineHeight: Math.ceil(Style.font.caption * 1.35)
  // The lines there is room for: its title's, then one for its time, where
  // that is not cut, and one for its place.
  readonly property int lines: Math.max(1, Math.floor((height - Style.space(4)) / lineHeight))
  readonly property bool timed: lines > 1 && short.advanceWidth <= words.width
  readonly property string from: calendar.clock(occ.start)
  readonly property string time: from + "–" + calendar.clock(stretch >= 0 ? Model.atMinutes(day, stretch) : occ.end)

  // Quiet words, to be read on the box's colour.
  readonly property color soft: Commons.Color.quieter(Commons.Color.foreground, color, 0.72)

  occ: modelData.occ
  under: edge.visible ? edge.height : 0
  x: modelData.column * columnWidth / modelData.columns + Style.space(2)
  y: modelData.top * hourHeight / 60
  width: columnWidth / modelData.columns - Style.space(4)
  height: Math.max(Style.space(14), (bottomMinutes - modelData.top) * hourHeight / 60 - Style.space(1))
  z: stretch >= 0 ? 5 : 1
  radius: Style.smallRadius
  color: Qt.tint(Commons.Color.background, Qt.alpha(tint, hot || stretch >= 0 ? 0.36 : 0.24))
  clip: true

  onActiveFocusChanged: if (activeFocus) calendar.reveal(box)

  Rectangle {
    x: Style.space(3)
    y: x
    width: Style.space(3)
    height: parent.height - 2 * y
    radius: width / 2
    color: box.tint
  }

  Column {
    x: Style.space(10)
    y: Style.space(2)
    width: parent.width - x - Style.space(4)

    Words {
      id: words
      width: parent.width
      text: box.title
      font.pixelSize: Style.font.caption
      font.bold: true
      lineHeight: box.lineHeight
      lineHeightMode: Text.FixedHeight
      // A word is never cut in two: with one that does not fit, the title is
      // one line, and ends in an ellipsis.
      wrapMode: maximumLineCount > 1 && longest.advanceWidth <= width ? Text.WordWrap : Text.NoWrap
      maximumLineCount: box.timed ? box.lines - 1 : box.lines
    }
    // The whole time, or its start, or none: never a part of it.
    Words {
      id: clock
      visible: box.timed
      width: parent.width
      text: long.advanceWidth <= width ? box.time : box.from
      color: box.soft
      font.pixelSize: Style.font.caption
      lineHeight: box.lineHeight
      lineHeightMode: Text.FixedHeight
    }
    Words {
      visible: box.item.location !== "" && clock.visible && box.lines > words.lineCount + 1
      width: parent.width
      text: box.item.location
      color: box.soft
      font.pixelSize: Style.font.caption
      lineHeight: box.lineHeight
      lineHeightMode: Text.FixedHeight
    }
  }

  TextMetrics { id: long; font: clock.font; text: box.time }
  TextMetrics { id: short; font: clock.font; text: box.from }
  TextMetrics {
    id: longest
    font: words.font
    text: box.title.split(/\s+/).reduce(function (a, b) { return b.length > a.length ? b : a }, "")
  }

  MouseArea {
    id: edge
    visible: box.occ.end <= Model.addDays(box.day, 1) && !box.item.readOnly
    anchors.bottom: parent.bottom
    width: parent.width
    height: Style.space(6)
    z: 3
    preventStealing: true
    cursorShape: Qt.SizeVerCursor
    onPressed: box.calendar.focusKeys()
    onPositionChanged: function (mouse) {
      var y = mapToItem(box.parent, mouse.x, mouse.y).y
      box.stretch = Math.max(box.modelData.top + 15, Math.min(1440, Model.snap(y * 60 / box.hourHeight, 15)))
    }
    onReleased: {
      if (box.stretch < 0) return
      var end = Model.atMinutes(box.day, box.stretch)
      box.stretch = -1
      if (end !== box.occ.end) box.calendar.resizeEvent(box.occ, end)
    }
    onCanceled: box.stretch = -1
  }
}
