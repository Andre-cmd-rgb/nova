import QtQuick
import Quickshell.Io
import qs.Commons as Commons

// What a see-through bar is read by: `nova-theme bar` looks at the background
// where the bar is and picks the text's colour, the theme's text or its
// background, and the shade it needs behind it (src/theme/src/bar.rs). Until
// it answers, the bar keeps the theme's solid look.
Item {
  id: seeThrough

  property bool wanted: false
  property int thickness: 0
  // The screens, "<width>x<height>" each, and "=<path>" after it for one with
  // a background of its own: the text has to read on all of them.
  property var screens: []
  property color text
  property color backdrop
  // The screen still shows the last background, as the next is being read.
  property bool early: false

  // What the bar draws: whether it is see-through, its text's colour, the
  // shade's and its opacity at the screen's edge, and whether a change of
  // these fades.
  property bool shown: false
  property color colour: text
  property color shade: backdrop
  property real strength: 0
  property bool fades: true

  // A test has its own.
  property var pickCommand: ["nova-theme", "bar"]
  // Its last answer, until the bar shows it.
  property var picked: null
  // Something changed while the picker ran: its answer is dropped, and it is
  // asked again.
  property bool stale: false

  visible: false

  function want(on) {
    wanted = on
  }

  onWantedChanged: {
    if (wanted) return ask()
    fades = false
    shown = false
    colour = text
    strength = 0
    fadeAgainSoon()
  }

  function ask() {
    if (wanted && screens.length > 0) soon.restart()
    else colour = text
  }

  // "<#ink> <#shade> <strength>"; anything else is not an answer.
  function answered(line) {
    if (stale) return
    picked = /^(#[0-9A-Fa-f]{6}) (#[0-9A-Fa-f]{6}) ([0-9]+(?:\.[0-9]+)?)$/.exec(String(line || "").trim()) ?? picked
    show()
  }

  // With the background it is for, not before.
  onEarlyChanged: show()
  function show() {
    if (early || !picked) return
    fades = false
    colour = picked[1]
    shade = picked[2]
    strength = Math.max(0, Math.min(1, Number(picked[3])))
    picked = null
    if (wanted) shown = true
    fadeAgainSoon()
  }

  // Once the change has been drawn.
  function fadeAgainSoon() {
    Qt.callLater(function() {
      Qt.callLater(function() { seeThrough.fades = true })
    })
  }

  onThicknessChanged: ask()
  onScreensChanged: ask()
  onTextChanged: ask()
  onBackdropChanged: ask()

  // One ask for a burst of changes.
  Timer {
    id: soon
    interval: seeThrough.shown ? 120 : 0
    onTriggered: {
      if (!seeThrough.wanted) return
      if (picker.running) {
        seeThrough.stale = true
        return
      }
      const opaque = color => String(Qt.rgba(color.r, color.g, color.b, 1))
      picker.command = seeThrough.pickCommand.concat(["top", String(seeThrough.thickness),
        opaque(seeThrough.text), opaque(seeThrough.backdrop)], seeThrough.screens)
      picker.running = true
    }
  }

  Process {
    id: picker
    onExited: {
      if (!seeThrough.stale) return
      seeThrough.stale = false
      soon.restart()
    }
    stdout: SplitParser {
      onRead: function(line) { seeThrough.answered(line) }
    }
  }

  // A new theme or background.
  FileView {
    path: Commons.Color.stateHome + "/nova/current"
    watchChanges: true
    printErrors: false
    onFileChanged: seeThrough.ask()
  }
}
