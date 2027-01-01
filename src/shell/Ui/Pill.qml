import QtQuick
import qs.Commons
import qs.Commons as Commons

// A card a little above the bottom of the screen, one row high: the
// dictation's and every card of the OSD, in a PillWindow. All are of one
// size, the volume's, wider only for words that need the room.
//
// What it shows goes on a row <rowWidth> wide, in the middle of the pill and
// clipped to it while it grows or shrinks. Its sizes are for the pieces: an
// icon at <glyphSize>, its ink at most <inkMax> wide and <inkHeight> tall;
// words at <wordsSize>, cut short at <wordsMax>; <gap> between them; a level
// <barLength> long.
//
// The pill and its row stand on whole pixels of the screen's, of which
// <ratio> are one of the pill's: between two, an edge is soft.
BorderSurface {
  id: pill

  property real rowWidth: 0
  property real ratio: 1
  default property alias content: row.data

  readonly property int rowHeight: Style.spacing.pillRowHeight
  readonly property int gap: Style.spacing.pillGap
  readonly property int glyphSize: Style.font.title
  readonly property int wordsSize: Style.font.body
  readonly property int wordsMax: Style.space(420)
  readonly property int barLength: Style.space(112)
  readonly property font glyphType: Qt.font({ family: Style.font.family, pixelSize: glyphSize })
  readonly property font wordsType: Qt.font({ family: Style.font.family, pixelSize: wordsSize })
  readonly property int inkMax: 2 * glyphSize
  readonly property int inkHeight: Math.max(1, Math.round(speaker.tightBoundingRect.height))

  // The volume's row: its speaker, the level and the widest readout.
  readonly property real levelInk: speaker.tightBoundingRect.width
  readonly property real readoutWidth: widestReadout.advanceWidth
  readonly property int levelRowWidth: Math.min(Math.ceil(levelInk), inkMax) + gap + barLength + gap + Math.ceil(readoutWidth)

  readonly property real fullWidth: snap(inset.left + Math.max(Math.ceil(rowWidth), levelRowWidth) + inset.right)
  readonly property real fullHeight: snap(inset.top + rowHeight + inset.bottom)

  function snap(v) {
    const r = ratio > 0 ? ratio : 1
    return Math.round(v * r) / r
  }

  padding: Style.spacing.pillPadding
  width: fullWidth
  height: fullHeight
  radius: Style.cornerRadius
  color: Commons.Color.popups.background
  frame: Border.surfaceSpec("popups", "border", Commons.Color.popups.border, Style.surfaceBorderWidth)

  TextMetrics {
    id: speaker
    font: pill.glyphType
    text: "\u{F028}"
  }

  TextMetrics {
    id: widestReadout
    font: pill.wordsType
    text: "100%"
  }

  Item {
    x: pill.inset.left
    y: pill.inset.top
    width: Math.max(0, pill.width - pill.inset.left - pill.inset.right)
    height: pill.rowHeight
    clip: true

    Item {
      id: row
      // Where it stands in the pill at its full width, less what the pill's
      // left edge is short of its place there: each rounded on its own, the
      // two moved a pixel apart as the pill grew.
      x: pill.snap(pill.inset.left + (pill.fullWidth - pill.inset.left - pill.inset.right - width) / 2)
        - pill.inset.left - (pill.fullWidth - pill.width) / 2
      width: pill.rowWidth
      height: pill.rowHeight
    }
  }
}
