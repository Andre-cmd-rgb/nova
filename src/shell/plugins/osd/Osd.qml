import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "OsdModel.js" as Face

// The on-screen display: a pill a little above the bottom of the screen,
// for a moment, with an icon and a level (the volume, the brightness, the
// keyboard's light) or an icon and a few words ("Launching Files…").
// nova-osd calls it up through the osd IPC target, the keys and the panels
// through the shell's summon. It never takes a click or a key.
//
// Every face is a pill (Ui/Pill.qml) in a pill's window (Ui/PillWindow.qml):
// the volume's card is the measure every pill takes, the dictation's too,
// and every face here has its height, and at least its width. Each is drawn
// as the dictation's messages are: the icon, the level and the words at the
// pill's sizes, a pill's gap apart. The OSD and the dictation share one
// place (Commons/Bottom.qml): while a card is up the dictation's pill waits
// out of sight, and is back when the card has gone.
Item {
  id: osd

  // Up; the shell reads it to tell whether the plugin is open.
  property bool opened: false
  // Drawn while it holds the bottom of the screen, where the dictation's pill
  // shows too; the card takes it from the pill for its moment.
  readonly property bool seen: opened && Bottom.holder === "osd"
  property var face: Face.parse({})
  readonly property Pill card: window.pill
  // The pieces as the pill sets them out, a level's beside the volume's
  // speaker and its widest readout, the pill's measure.
  readonly property var spots: Face.layout(face, {
    ink: iconInk.tightBoundingRect.width,
    widestInk: card.levelInk,
    inkMax: card.inkMax,
    readout: card.readoutWidth,
    words: wordsRun.advanceWidth,
    gap: card.gap,
    bar: card.barLength,
    wordsMax: card.wordsMax
  })

  // A request as Face.parse takes it, as JSON; one that is not JSON is
  // dropped. The card goes after the request's duration, or stays for 0.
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

  // The icon is measured by its ink, as Nerd Font glyphs spill out of
  // their cells; the words by their advance.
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

  // The window is the room for a card: a screen-sized one was a whole
  // screen to redraw at each step of a held key, and for Hyprland to fade.
  // It never takes a click or a key.
  PillWindow {
    id: window
    name: "nova-osd"
    shown: osd.seen
    rowWidth: osd.spots.width

    // The pieces side by side, each where Face.layout puts it, the row in
    // the middle of the pill. The glyph's ink, not its cell, in the middle
    // of its column.
    Line {
      x: Math.round((osd.spots.column - osd.spots.ink) / 2 - iconInk.tightBoundingRect.x)
      text: osd.face.glyph
      font: osd.card.glyphType
    }

    // The level, which slides to a new one while the card is up.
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

    // A readout ends at the padding, any room to spare in the gap
    // before it; words stop short with an ellipsis.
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
