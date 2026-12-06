import QtQuick
import qs.Commons
import qs.Commons as Commons

// A pill: a card a little above the bottom of the screen, one row high, in
// the popups' colours, shown in a PillWindow (Ui/PillWindow.qml). The
// dictation's and every card of the OSD (the volume, the brightness, a
// notice in words) are pills, and the volume's card is the measure of them
// all: every pill is its height, its padding, corner and frame, and at least
// its width, whatever it shows; one wider only for words that need the
// room. What it shows is drawn as heavy as the volume's: its ink no taller
// than the speaker's (<inkHeight>), which a drawing of the pill's own, such
// as the dictation's wave, takes as its height. The dictation's pill looked
// bigger than the volume's when its wave filled the whole row, twice as
// tall as the speaker (tests/qml/pill-size-test.qml measures the pixels).
//
// What it shows goes in it, on a row <rowWidth> wide and the pill's row
// high, in the middle of the pill, inside the padding, clipped to it while
// the pill grows or shrinks. Its window grows or shrinks it about its
// middle, and the row keeps still meanwhile. The pill's size and the row's
// place are whole pixels of the screen's at its scale, <ratio> (1.6 on
// the P1's panel), so that its edges are sharp: at 1.6 a pill 54 px tall
// is 86.4 of the screen's, and its lower edge, between two of them, was
// drawn soft. Its pieces are drawn at the pill's sizes: an
// icon at <glyphSize> (<glyphType>), its ink at most <inkMax> wide, words at
// <wordsSize> (<wordsType>) and cut short at <wordsMax>, <gap> apart, and a
// level or a progress line <barLength> long.
BorderSurface {
  id: pill

  // How wide what it shows is: the pill is that, or the volume's row if
  // that is wider, and its padding and frame.
  property real rowWidth: 0
  // How many of the screen's pixels one of the pill's is: its window's.
  property real ratio: 1
  default property alias content: row.data

  readonly property int rowHeight: Style.spacing.pillRowHeight
  readonly property int gap: Style.spacing.pillGap
  readonly property int glyphSize: Style.font.title
  readonly property int wordsSize: Style.font.body
  readonly property int wordsMax: Style.space(420)
  readonly property int barLength: Style.space(110)
  readonly property font glyphType: Qt.font({ family: Style.font.family, pixelSize: glyphSize })
  readonly property font wordsType: Qt.font({ family: Style.font.family, pixelSize: wordsSize })
  // The most ink an icon is given: twice its type's size (the widest Nerd
  // Font glyphs take about one and a half).
  readonly property int inkMax: 2 * glyphSize

  // The measure, the volume's card: its speaker with three waves (the
  // widest icon a level shows), a gap, the level, a gap and its widest
  // readout. The speaker's ink is measured, as Nerd Font glyphs spill out of
  // their cells; the readout by its advance.
  readonly property real levelInk: speaker.tightBoundingRect.width
  readonly property real readoutWidth: widestReadout.advanceWidth
  readonly property int levelRowWidth: Math.min(Math.ceil(levelInk), inkMax) + gap + barLength + gap + Math.ceil(readoutWidth)
  // How tall a piece's ink is drawn: the speaker's.
  readonly property int inkHeight: Math.max(1, Math.round(speaker.tightBoundingRect.height))

  // The pill's full size, for the window that holds it: what it shows to
  // the whole pixel up, as the volume's row is, and the pill to the
  // screen's whole pixel.
  readonly property real fullWidth: snap(inset.left + Math.max(Math.ceil(rowWidth), levelRowWidth) + inset.right)
  readonly property real fullHeight: snap(inset.top + rowHeight + inset.bottom)

  // <v> to the nearest whole pixel of the screen's.
  function snap(v) {
    const r = ratio > 0 ? ratio : 1
    return Math.round(v * r) / r
  }

  padding: Style.spacing.pillPadding
  width: fullWidth
  height: fullHeight
  radius: Style.cornerRadius
  color: Util.alpha(Commons.Color.popups.background, 0.97)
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

  // The room inside the padding, which clips; the row in its middle.
  Item {
    x: pill.inset.left
    y: pill.inset.top
    width: Math.max(0, pill.width - pill.inset.left - pill.inset.right)
    height: pill.rowHeight
    clip: true

    Item {
      id: row
      // In the middle of the pill as it is at its full width, and as far
      // back as the pill's left edge has moved out of its place there:
      // each set to the pixel on its own, the pill's place and the row's
      // in it moved a pixel apart and back as the pill grew or shrank.
      x: pill.snap(pill.inset.left + (pill.fullWidth - pill.inset.left - pill.inset.right - width) / 2)
        - pill.inset.left - (pill.fullWidth - pill.width) / 2
      width: pill.rowWidth
      height: pill.rowHeight
    }
  }
}
