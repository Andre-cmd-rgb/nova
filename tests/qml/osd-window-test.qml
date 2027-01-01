// platform: wayland
import QtQuick
import Quickshell
import qs.Commons as Commons
import "plugins/dictation"
import "plugins/osd"

// The display's window keeps one size whatever it shows, with each card at
// its top, in the middle: Hyprland would draw a window that changes into the
// size of the one before. A card is the dictation's but for its width, and a
// short message's is as wide as a level's. What is drawn of it is measured in
// tests/qml/pill-size-test.qml.
ShellRoot {
  id: test

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  Osd { id: osd }
  Dictation { id: dictation }

  // A window is no Item: it is among the plugin's data, not its children.
  function windowOf(plugin) {
    for (let i = 0; i < plugin.data.length; i++) {
      const o = plugin.data[i]
      if (o && o.contentItem !== undefined && o.implicitWidth !== undefined) return o
    }
    return null
  }

  // The cards under <item> (a framed surface: an inset and a frame), the
  // ones drawn only, or all.
  function cards(item, drawnOnly) {
    let found = []
    for (let i = 0; i < item.children.length; i++) {
      const c = item.children[i]
      if (drawnOnly && !(c.visible && c.opacity > 0)) continue
      if (c.inset !== undefined && c.frame !== undefined) found.push(c)
      else found = found.concat(cards(c, drawnOnly))
    }
    return found
  }

  function levelFill(item) {
    for (let i = 0; i < item.children.length; i++) {
      const c = item.children[i]
      if (c.fraction !== undefined && c.fill !== undefined && c.visible) return c.children[1].color
      const found = levelFill(c)
      if (found) return found
    }
    return null
  }

  // What makes a card look the size it is, but for its width.
  function face(card) {
    return JSON.stringify({ height: card.height, inset: card.inset, edge: card.edge, radius: card.radius, color: String(card.color) })
  }

  readonly property var faces: [
    { value: "40", max: "100", progressText: "40%" },
    { icon: "brightness", value: "100" },
    { icon: "media-play", message: "A song with a very long name, by a band with a longer one" },
    { icon: "microphone-muted", message: "Microphone muted" },
    { icon: "microphone", message: "Microphone on" },
    { icon: "keyboard", message: "" }
  ]
  property int step: 0
  property var seen: []

  Timer {
    id: next
    interval: 150
    repeat: true
    onTriggered: test.look()
  }

  function look() {
    const window = windowOf(osd)
    if (step > 0 && window) {
      const drawn = cards(window.contentItem, true)
      const card = drawn[0]
      seen.push({
        one: drawn.length === 1,
        face: face(card),
        width: window.implicitWidth,
        height: window.implicitHeight,
        inside: card.width <= window.implicitWidth && card.height <= window.implicitHeight,
        top: Math.abs(card.y) < 0.5,
        // Centred to the whole pixel.
        middle: Math.abs(card.x + card.width / 2 - window.implicitWidth / 2) <= 0.5,
        cardWidth: card.width,
        // A level's line: filled in the card's text colour, as a slider is.
        fill: levelFill(card)
      })
    }
    if (step < faces.length) {
      osd.open(JSON.stringify(Object.assign({ duration: "0" }, faces[step])))
      step++
      return
    }
    next.stop()
    const first = seen[0]
    check(window !== null && first.width > 0 && first.height > 0, "the window has a size")
    check(seen.every(s => s.width === first.width && s.height === first.height), "one size for every face")
    check(seen.every(s => s.inside), "every card inside the window")
    check(seen.every(s => s.top && s.middle), "every card at the window's top, in the middle")
    check(seen.every(s => s.one), "one card drawn at a time")
    check(seen.filter(s => s.fill !== null).length === 2 && seen.every(s => s.fill === null || Qt.colorEqual(s.fill, Commons.Color.popups.text)),
      "a level fills in the card's text colour, as a slider does")
    check(seen[3].cardWidth === seen[0].cardWidth && seen[4].cardWidth === seen[0].cardWidth && seen[2].cardWidth > seen[0].cardWidth,
      "a short notice is the volume's card's width, long words widen it")
    const pill = cards(windowOf(dictation).contentItem, false)
    check(pill.length === 1 && pill[0].height > 0 && seen.every(s => s.face === face(pill[0])),
      "every card, a level's too, is the dictation's card but for its width")
    shown = cards(window.contentItem, true)[0]
    osd.close()
  }

  // There at once, whatever it shows, and gone with a fade.
  property var shown: null
  property var strengths: []
  Connections {
    target: test.shown
    function onOpacityChanged() {
      test.strengths.push(test.shown.opacity)
      if (test.shown.opacity === 1) {
        test.check(test.strengths.length === 1, "one that comes back is there at once")
        console.log("DONE")
        Qt.quit()
      } else if (test.shown.opacity === 0) {
        test.check(test.strengths.length > 1, "it goes with a fade (" + test.strengths.length + " steps)")
        test.strengths = []
        osd.open(JSON.stringify(Object.assign({ duration: "0" }, test.faces[0])))
      }
    }
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(() => next.start())
}
