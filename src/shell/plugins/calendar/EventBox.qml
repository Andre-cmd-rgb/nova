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
  // The lines there is room for: its title's, then one for its time and one
  // for its place.
  readonly property int lines: Math.max(1, Math.floor((height - Style.space(4)) / lineHeight))
  readonly property string from: calendar.clock(occ.start)
  readonly property string time: from + "–" + calendar.clock(stretch >= 0 ? Model.atMinutes(day, stretch) : occ.end)

  occ: modelData.occ
  under: edge.visible ? edge.height : 0
  x: modelData.column * columnWidth / modelData.columns + Style.space(2)
  y: modelData.top * hourHeight / 60
  width: columnWidth / modelData.columns - Style.space(4)
  height: Math.max(Style.space(14), (bottomMinutes - modelData.top) * hourHeight / 60 - Style.space(1))
  z: stretch >= 0 ? 5 : 1
  radius: Style.smallRadius
  color: tint
  clip: true

  onActiveFocusChanged: if (activeFocus) calendar.reveal(box)

  // The box is its colour, and this all of it but a stripe at the left.
  Rectangle {
    x: Style.space(3)
    width: parent.width - x
    height: parent.height
    topRightRadius: box.radius
    bottomRightRadius: box.radius
    color: Qt.tint(Commons.Color.background, Qt.alpha(box.tint, box.hot || box.stretch >= 0 ? 0.36 : 0.24))
  }

  Column {
    x: Style.space(8)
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
      wrapMode: box.lines > 2 ? Text.Wrap : Text.NoWrap
      maximumLineCount: Math.max(1, box.lines - 1)
    }
    // The whole time, or its start, or none: never a part of it.
    Words {
      id: clock
      visible: box.lines > words.lineCount && short.advanceWidth <= width
      width: parent.width
      text: long.advanceWidth <= width ? box.time : box.from
      quiet: true
      font.pixelSize: Style.font.caption
      lineHeight: box.lineHeight
      lineHeightMode: Text.FixedHeight
    }
    Words {
      visible: box.item.location !== "" && clock.visible && box.lines > words.lineCount + 1
      width: parent.width
      text: box.item.location
      quiet: true
      font.pixelSize: Style.font.caption
      lineHeight: box.lineHeight
      lineHeightMode: Text.FixedHeight
    }
  }

  TextMetrics { id: long; font: clock.font; text: box.time }
  TextMetrics { id: short; font: clock.font; text: box.from }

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
