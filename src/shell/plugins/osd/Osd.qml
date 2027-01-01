import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "OsdModel.js" as Face

// The on-screen display: a pill a little above the bottom of the screen, for
// a moment, with an icon and a level (the volume, the brightness) or an icon
// and a few words ("Launching Files…"). nova-osd calls it up through the osd
// IPC target, the keys and the panels through the shell's summon. It never
// takes a click or a key. It is there at once, and a new face takes the
// place of the one there; the dictation's pill, which has the same place
// (Commons/Bottom.qml), waits out of sight meanwhile.
Item {
  id: osd

  // Up; the shell reads it to tell whether the plugin is open.
  property bool opened: false
  // Drawn while it holds the bottom of the screen.
  readonly property bool seen: opened && Bottom.holder === "osd"
  property var face: Face.parse({})
  readonly property Pill card: window.pill
  readonly property var spots: Face.layout(face, {
    ink: iconInk.tightBoundingRect.width,
    widestInk: card.levelInk,
    inkMax: card.inkMax,
    readout: card.readoutWidth,
    words: wordsRun.advanceWidth,
    gap: card.gap,
    bar: card.barLength,
    // No wider than the screen.
    wordsMax: Math.min(card.wordsMax, (window.screen ? window.screen.width : Infinity) - 2 * Style.gapsOut - card.inset.left - card.inset.right - card.inkMax - card.gap)
  })

  // A request as Face.parse takes it, as JSON; one that is not is dropped.
  function open(requestJson) {
    var next
    try {
      next = Face.parse(JSON.parse(requestJson || "{}"))
    } catch (e) {
      return
    }
    face = next
    opened = true
    Bottom.claim("osd", 1)
    away.stop()
    if (face.duration > 0) away.start()
  }

  function close() {
    opened = false
    Bottom.release("osd")
  }

  Timer {
    id: away
    interval: osd.face.duration
    onTriggered: osd.close()
  }

  IpcHandler {
    target: "osd"

    function show(requestJson: string): string {
      osd.open(requestJson)
      return "ok"
    }

    function close(): string {
      osd.close()
      return "ok"
    }
  }

  // By its ink, as Nerd Font glyphs spill out of their cells.
  TextMetrics {
    id: iconInk
    font: osd.card.glyphType
    text: osd.face.glyph
  }

  TextMetrics {
    id: wordsRun
    font: osd.card.wordsType
    text: osd.face.words
  }

  PillWindow {
    id: window
    name: "nova-osd"
    shown: osd.seen
    rowWidth: osd.spots.width

    // The glyph's ink, not its cell, in the middle of its column.
    Line {
      x: Math.round((osd.spots.column - osd.spots.ink) / 2 - iconInk.tightBoundingRect.x)
      text: osd.face.glyph
      font: osd.card.glyphType
    }

    ProgressLine {
      visible: osd.face.level
      anchors.verticalCenter: parent.verticalCenter
      x: osd.spots.barX
      width: osd.card.barLength
      ink: Commons.Color.popups.text
      // A level one sets fills in the text colour, as a slider does.
      fill: Commons.Color.popups.text
      fraction: osd.face.fill
      slides: osd.opened
    }

    Line {
      visible: osd.face.words !== ""
      x: osd.spots.textX
      width: osd.spots.textWidth
      horizontalAlignment: osd.face.level ? Text.AlignRight : Text.AlignLeft
      text: osd.face.words
      font: osd.card.wordsType
      elide: Text.ElideRight
      maximumLineCount: 1
    }
  }

  component Line: Text {
    anchors.verticalCenter: parent.verticalCenter
    textFormat: Text.PlainText
    color: Commons.Color.popups.text
  }
}
