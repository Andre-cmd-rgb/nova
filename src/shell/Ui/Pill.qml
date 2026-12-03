import QtQuick
import qs.Commons
import qs.Commons as Commons

// A pill: a card a little above the bottom of the screen, one row high, in
// the popups' colours. The dictation's and every card of the OSD (the
// volume, the brightness, a notice in words) are pills, so they have one
// height, padding, corner and frame, whatever they show. What it shows goes
// in it, on a row <rowWidth> wide and the pill's row high, inside the
// padding, clipped to it while the pill grows or shrinks. Its pieces are
// drawn at the pill's sizes: an icon at <glyphSize>, words at <wordsSize>
// and cut short at <wordsMax>, <gap> apart, and a level or a progress line
// <barLength> long.
BorderSurface {
  id: pill

  // How wide the row is: the pill is that and its padding and frame.
  property real rowWidth: 0
  default property alias content: row.data

  readonly property int rowHeight: Style.spacing.pillRowHeight
  readonly property int gap: Style.spacing.pillGap
  readonly property int glyphSize: Style.font.title
  readonly property int wordsSize: Style.font.body
  readonly property int wordsMax: Style.space(420)
  readonly property int barLength: Style.space(110)

  // The pill's full height, for a window that holds it.
  readonly property real fullHeight: inset.top + rowHeight + inset.bottom

  padding: Style.spacing.pillPadding
  width: inset.left + rowWidth + inset.right
  height: fullHeight
  radius: Style.cornerRadius
  color: Util.alpha(Commons.Color.popups.background, 0.97)
  frame: Border.surfaceSpec("popups", "border", Commons.Color.popups.border, Style.surfaceBorderWidth)

  Item {
    id: row
    x: pill.inset.left
    y: pill.inset.top
    width: Math.max(0, pill.width - pill.inset.left - pill.inset.right)
    height: pill.rowHeight
    clip: true
  }
}
