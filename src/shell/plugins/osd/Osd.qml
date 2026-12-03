import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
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
// Every face is a pill (Ui/Pill.qml), the dictation's size, drawn as its
// messages are: the icon, the level and the words at the pill's sizes, a
// pill's gap apart. The two share one place, their bottom edges level
// (Commons/Bottom.qml): while a card is up the dictation's pill waits out
// of sight, and is back when the card has gone.
Item {
  id: osd

  // Up; the shell reads it to tell whether the plugin is open.
  property bool opened: false
  // Drawn while it holds the bottom of the screen, where the dictation's pill
  // shows too; the card takes it from the pill for its moment.
  readonly property bool seen: opened && Bottom.holder === "osd"
  property var face: Face.parse({})
  // The type of the icon and of the words, the pill's.
  readonly property font glyphType: Qt.font({ family: Style.font.family, pixelSize: card.glyphSize })
  readonly property font wordsType: Qt.font({ family: Style.font.family, pixelSize: card.wordsSize })
  // The pieces as the pill sets them out. An icon's ink is given at most
  // twice its type's size (the widest Nerd Font glyphs take about one and a
  // half).
  readonly property var sizes: ({
    inkMax: 2 * card.glyphSize,
    readout: widestReadout.advanceWidth,
    gap: card.gap,
    bar: card.barLength,
    wordsMax: card.wordsMax
  })
  readonly property var spots: Face.layout(face, Object.assign({
    ink: iconInk.tightBoundingRect.width,
    widestInk: widestIconInk.tightBoundingRect.width,
    words: wordsRun.advanceWidth
  }, sizes))

  // The window: room for the widest pill any face makes, with the pill at
  // its foot, in the middle. A window the pill's own size took a new size
  // with each face, and Hyprland could draw a face into the size of the one
  // before it: "Microphone on" in the room of "Microphone muted", the card's
  // right edge smeared over the rest as a lavender block.
  readonly property real roomWidth: card.inset.left + Face.room(sizes) + card.inset.right
  readonly property real roomHeight: card.fullHeight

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
    font: osd.glyphType
    text: osd.face.glyph
  }

  TextMetrics {
    id: widestIconInk
    font: osd.glyphType
    text: Face.widestIcon
  }

  TextMetrics {
    id: wordsRun
    font: osd.wordsType
    text: osd.face.words
  }

  TextMetrics {
    id: widestReadout
    font: osd.wordsType
    text: Face.widestReadout
  }

  // The window is the room for a card: a screen-sized one was a whole
  // screen to redraw at each step of a held key, and for Hyprland to fade.
  PanelWindow {
    visible: osd.seen
    anchors.bottom: true
    margins.bottom: Bottom.foot
    implicitWidth: Math.ceil(osd.roomWidth)
    implicitHeight: Math.ceil(osd.roomHeight)
    color: "transparent"
    WlrLayershell.namespace: "nova-osd"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    // No input region: a click lands on whatever is under the card.
    mask: Region {}

    Pill {
      id: card
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.bottom: parent.bottom
      rowWidth: osd.spots.width
      opacity: osd.seen ? 1 : 0

      // The pieces side by side, each where Face.layout puts it. The glyph's
      // ink, not its cell, in the middle of its column.
      Line {
        x: Math.round((osd.spots.column - osd.spots.ink) / 2 - iconInk.tightBoundingRect.x)
        text: osd.face.glyph
        font: osd.glyphType
      }

      // The level, which slides to a new one while the card is up.
      ProgressLine {
        visible: osd.face.level
        anchors.verticalCenter: parent.verticalCenter
        x: osd.spots.barX
        width: card.barLength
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
        font: osd.wordsType
        elide: Text.ElideRight
        maximumLineCount: 1
      }
    }
  }

  component Line: Text {
    anchors.verticalCenter: parent.verticalCenter
    textFormat: Text.PlainText
    color: Commons.Color.popups.text
  }
}
