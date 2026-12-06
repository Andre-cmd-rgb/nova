import QtQuick
import Quickshell
import Quickshell.Io

// Every pill at the bottom of the screen looks the size of the volume's
// card, as drawn, at the scale of the test's screen (its `// scale:` line,
// NOVA_TEST_SCALE): tests/qml/pill-size-test.qml at 1, as on a 1440p
// monitor, and pill-size-p1-test.qml at 1.6, as on the P1's panel. A test
// gives it the real Osd.qml and Dictation.qml, on a headless compositor:
//
//   Osd { id: osd }
//   Dictation { id: dictation }
//   PillSizes { osd: osd; dictation: dictation }
//
// Each pill's window is grabbed and its pixels measured over a backdrop no
// pill has. The dictation's pill looked bigger than the volume's while
// their sizes in code were one: its wave filled the whole row, twice the
// speaker's height, and at a scale of 1.6 its window set it a pixel
// taller. So each pill, the OSD's level and notice cards and the
// dictation's in each of its looks, has, against the volume's card:
//
//   - its height, and its frame, to the pixel;
//   - its width to the pixel, but for one whose words need more room,
//     which is no narrower;
//   - its ink (the tallest column of pixels that are not the pill's fill
//     or frame) no taller, by more than a pixel, than the speaker's, and
//     the wave at the loudest voice as tall, within a pixel;
//   - its top edge as far above the bottom of the screen.
//
// And every pill, the volume's too, has its four edges on whole pixels of
// the screen's: the pixel in the middle of each edge is the frame's, as
// the one inside it is, not the frame blurred into what is behind it (at
// 1.6 every pill's lower edge was once 86.4 pixels down, and words ended
// a pill between two pixels at any scale). What a pill shows keeps still
// while the pill grows or shrinks to it, at every width on the way: each
// set to the pixel on its own, the pill's place and the row's in it once
// moved a pixel apart and back.
//
// A pill is grabbed once it is still: its window up at the screen's
// scale, the pill at its full width, size and opacity, and the wave held
// still (Dictation's waving, which this turns off) with its first bar at
// its top, every bar's height whole, as each is when its move is over.
Scope {
  id: sizes

  property var osd: null
  property var dictation: null
  // The screen's scale, each pill window's ratio once it is up.
  readonly property real ratio: Number(Quickshell.env("NOVA_TEST_SCALE")) || 1
  readonly property string home: Quickshell.env("HOME")

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  Waiter { id: waiter }

  // A window is no Item: it is among the plugin's data, not its children.
  function windowOf(plugin) {
    for (let i = 0; i < plugin.data.length; i++) {
      const o = plugin.data[i]
      if (o && o.contentItem !== undefined && o.implicitWidth !== undefined) return o
    }
    return null
  }

  function pluginOf(pill) { return pill.plugin === "osd" ? osd : dictation }

  // The backdrop, a green no pill has, filling each pill's window, the pill
  // moved onto it where it was: the backdrop is what is grabbed (a window's
  // own content item cannot be).
  readonly property color backdrop: "#00ff00"
  property var backdrops: ({})
  Component {
    id: backdropKind
    Rectangle { anchors.fill: parent; color: sizes.backdrop }
  }

  function backdropOf(name, window) {
    if (!backdrops[name]) {
      const made = backdropKind.createObject(window.contentItem)
      window.pill.parent = made
      backdrops[name] = made
    }
    return backdrops[name]
  }

  // The row a pill shows its pieces on: the one child of its clipped room.
  function rowOf(card) {
    for (let i = 0; i < card.children.length; i++) {
      if (card.children[i].clip) return card.children[i].children[0]
    }
    return null
  }

  // The wave's bars, wherever they are drawn in the pill.
  function barsOf(item) {
    let found = []
    for (let i = 0; i < item.children.length; i++) {
      const c = item.children[i]
      if (c.value !== undefined && c.index !== undefined) found.push(c)
      else found = found.concat(barsOf(c))
    }
    return found
  }

  FileView {
    id: grabbed
    blockLoading: true
    printErrors: false
  }

  // What a pill looks like, from its window's picture (a PPM, the screen's
  // pixels): its box, its frame, its ink, whether each of its edges is
  // sharp, and where its top is.
  function measure(path, window) {
    grabbed.path = ""
    grabbed.path = path
    const bytes = new Uint8Array(grabbed.data())
    let at = 0
    const field = () => {
      while (bytes[at] === 10 || bytes[at] === 32) at++
      let word = ""
      while (bytes[at] !== 10 && bytes[at] !== 32) word += String.fromCharCode(bytes[at++])
      return word
    }
    field()
    const w = Number(field()), h = Number(field())
    field()
    at++
    const start = at
    const px = (x, y) => { const i = start + (y * w + x) * 3; return [bytes[i], bytes[i + 1], bytes[i + 2]] }
    const apart = (p, q) => Math.abs(p[0] - q[0]) + Math.abs(p[1] - q[1]) + Math.abs(p[2] - q[2])
    const back = [0, 255, 0]
    let x0 = w, x1 = -1, y0 = h, y1 = -1
    for (let y = 0; y < h; y++) {
      for (let x = 0; x < w; x++) {
        if (apart(px(x, y), back) <= 40) continue
        x0 = Math.min(x0, x); x1 = Math.max(x1, x); y0 = Math.min(y0, y); y1 = Math.max(y1, y)
      }
    }
    if (x1 < 0) return null
    // The fill, the colour most of the box is.
    const counts = {}
    let fill = null, most = 0
    for (let y = y0; y <= y1; y++) {
      for (let x = x0; x <= x1; x++) {
        const key = px(x, y).join(",")
        counts[key] = (counts[key] || 0) + 1
        if (counts[key] > most) { most = counts[key]; fill = px(x, y) }
      }
    }
    // The frame: from the left edge along the middle row, to the fill.
    const mid = Math.round((y0 + y1) / 2), middle = Math.round((x0 + x1) / 2)
    let frame = 0
    while (x0 + frame <= x1 && apart(px(x0 + frame, mid), fill) > 6) frame++
    // An edge is sharp when its pixel is the frame's whole, as the one
    // inside it is: one that ends between two pixels is part backdrop.
    const sharp = (p, q) => apart(p, q) <= 12
    const edges = {
      top: sharp(px(middle, y0), px(middle, y0 + 1)),
      bottom: sharp(px(middle, y1), px(middle, y1 - 1)),
      left: sharp(px(x0, mid), px(x0 + 1, mid)),
      right: sharp(px(x1, mid), px(x1 - 1, mid))
    }
    // The ink: inside the frame and clear of its rounded corners, the pixels
    // well away from the fill; the tallest column of them.
    const clear = frame + 2
    const corner = Math.ceil(window.pill.radius * ratio) + clear
    const columns = {}
    for (let y = y0 + clear; y <= y1 - clear; y++) {
      for (let x = x0 + clear; x <= x1 - clear; x++) {
        const inCorner = (x - x0 < corner || x1 - x < corner) && (y - y0 < corner || y1 - y < corner)
        if (inCorner || apart(px(x, y), fill) <= 60) continue
        const c = columns[x] || [y, y]
        columns[x] = [Math.min(c[0], y), Math.max(c[1], y)]
      }
    }
    let tallest = 0
    for (const x in columns) tallest = Math.max(tallest, columns[x][1] - columns[x][0] + 1)
    return {
      w: x1 - x0 + 1,
      h: y1 - y0 + 1,
      frame: frame,
      ink: tallest,
      sharp: edges.top && edges.bottom && edges.left && edges.right,
      edges: edges,
      // How far its top edge is above the screen's bottom, in the screen's
      // pixels.
      top: Math.round(window.margins.bottom * ratio) + h - y0
    }
  }

  // The pills, each with how it is shown: the volume's card first, the
  // measure. <width> is "same" for one that is the volume card's width, or
  // "words" for one whose words may widen it; <ink> "same" for the wave at
  // the loudest, which is the speaker's height, or "most" for one no
  // taller.
  readonly property var pills: [
    { name: "the volume's card", plugin: "osd", show: { icon: "volume-high", value: "100" }, width: "same", ink: "same" },
    { name: "a quieter volume's", plugin: "osd", show: { value: "40", max: "100" }, width: "same", ink: "most" },
    { name: "the brightness's", plugin: "osd", show: { icon: "brightness", value: "70" }, width: "same", ink: "most" },
    { name: "the keyboard light's", plugin: "osd", show: { icon: "keyboard", value: "2", max: "3" }, width: "same", ink: "most" },
    { name: "a short notice", plugin: "osd", show: { icon: "microphone-muted", message: "Microphone muted" }, width: "same", ink: "most" },
    { name: "a player's long notice", plugin: "osd", show: { icon: "media-play", message: "A song with a very long name, by a band with a longer one" }, width: "words", ink: "most" },
    { name: "the wave at the loudest", plugin: "dictation", phase: "listening", peak: 0.4, loud: 1, width: "same", ink: "same" },
    { name: "the wave while it works the words out", plugin: "dictation", phase: "transcribing", width: "same", ink: "most" },
    { name: "getting a headset ready", plugin: "dictation", phase: "readying", width: "words", ink: "most" },
    { name: "the check", plugin: "dictation", phase: "done", width: "same", ink: "most" },
    { name: "a message", plugin: "dictation", phase: "message", width: "words", ink: "most" },
    { name: "the model's offer, and its hint", plugin: "dictation", phase: "offer", width: "words", ink: "most" },
    { name: "the download", plugin: "dictation", phase: "downloading", width: "words", ink: "most" },
    { name: "the download's check", plugin: "dictation", phase: "verifying", width: "words", ink: "most" }
  ]
  property int step: -1
  property var seen: []

  function show(pill) {
    dictation.cancel()
    osd.close()
    if (pill.plugin === "osd") {
      osd.open(JSON.stringify(Object.assign({ duration: "0" }, pill.show)))
      return
    }
    // The wave held still, its first bar at its top.
    dictation.waving = false
    dictation.wave = Math.PI / 2
    dictation.peak = pill.peak || 0
    dictation.loud = pill.loud || 0
    dictation.sounded = true
    dictation.microphone = null
    dictation.pressedAt = Date.now()
    if (pill.phase === "readying") {
      // A Bluetooth headset's microphone, silent until its call is up.
      dictation.pipewireNodes = [{ name: "bluez_input.AC_80_0A_11_22_33", description: "WH-1000XM5" }]
      dictation.sounded = false
      dictation.phase = "listening"
      dictation.microphone = "bluez_input.AC_80_0A_11_22_33"
    } else if (pill.phase === "message" || pill.phase === "offer") {
      dictation.messageIcon = pill.phase === "message" ? "󰍭" : "󰇚"
      dictation.message = pill.phase === "message" ? "The microphone stopped" : "Dictation needs a 669 MB speech model"
      dictation.hint = pill.phase === "message" ? "" : "Super+D downloads it"
      dictation.phase = pill.phase
    } else if (pill.phase === "downloading" || pill.phase === "verifying") {
      dictation.progress = 42
      dictation.verifying = pill.phase === "verifying"
      dictation.phase = "downloading"
    } else {
      dictation.phase = pill.phase
    }
  }

  // Whether a pill is up and still, to be grabbed.
  function still(pill) {
    const window = windowOf(pluginOf(pill))
    const card = window ? window.pill : null
    if (!card || !window.visible || Math.abs(window.devicePixelRatio - ratio) > 0.001) return false
    // At its size for that scale (PillWindow's whole pixels).
    if (window.width !== window.implicitWidth || window.height !== window.implicitHeight) return false
    // Not scaled or moved as it comes up, nor fading in.
    const at = card.mapToItem(card.parent, 0, 0)
    if (card.opacity !== 1 || at.x !== card.x || at.y !== card.y || card.width !== card.fullWidth) return false
    return pill.plugin !== "dictation" || barsOf(card).every(bar => bar.height === Math.round(bar.height))
  }

  function next() {
    step++
    if (step >= pills.length) return judge()
    const pill = pills[step]
    show(pill)
    waiter.when(() => still(pill), pill.name + " is up and still", grab)
  }

  function grab() {
    const pill = pills[step]
    const window = windowOf(pluginOf(pill))
    backdropOf(pill.plugin, window).grabToImage(result => {
      const path = sizes.home + "/pill-" + step + ".ppm"
      seen.push(result.saveToFile(path) ? Object.assign({ name: pill.name }, measure(path, window)) : { name: pill.name })
      next()
    })
  }

  // The last pill grows and shrinks, a tenth of a pixel at a time, where
  // its window would take it in steps: the row it shows stays where it is.
  function keepsStill() {
    const window = windowOf(dictation)
    const card = window.pill, row = rowOf(card)
    const full = card.fullWidth
    window.pops = false
    const places = []
    for (let w = full - 40; w <= full + 40; w += 0.1) {
      card.width = w
      places.push(row.mapToItem(card.parent, 0, 0).x)
    }
    card.width = Qt.binding(() => card.fullWidth)
    window.pops = true
    const moved = Math.max(...places) - Math.min(...places)
    check(row !== null && moved < 0.001, "what a pill shows keeps still while it grows or shrinks: moved " + moved)
  }

  function judge() {
    const volume = seen[0]
    const say = s => s.name + " " + JSON.stringify({ w: s.w, h: s.h, frame: s.frame, ink: s.ink, top: s.top, edges: s.edges })
    check(volume.w > 0 && volume.ink > 1, "the volume's card is drawn, and its speaker: " + say(volume))
    if (!(volume.ink > 1)) console.log("NEEDS a Nerd Font's speaker glyph, as Nova installs")
    check(volume.sharp, "its edges on the screen's whole pixels: " + say(volume))
    for (let i = 1; i < seen.length; i++) {
      const s = seen[i], pill = pills[i]
      check(s.h === volume.h && s.frame === volume.frame, "the volume card's height and frame: " + say(s))
      if (pill.width === "same") check(Math.abs(s.w - volume.w) <= 1, "the volume card's width: " + say(s))
      else check(s.w >= volume.w - 1, "at least the volume card's width: " + say(s))
      if (pill.ink === "same") check(Math.abs(s.ink - volume.ink) <= 1, "as tall as the volume card's speaker: " + say(s))
      else check(s.ink <= volume.ink + 1, "no taller than the volume card's speaker: " + say(s))
      check(s.top === volume.top, "its top as far above the screen's bottom: " + say(s))
      check(s.sharp, "its edges on the screen's whole pixels: " + say(s))
    }
    keepsStill()
    console.log("DONE")
    Qt.quit()
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(next)
}
