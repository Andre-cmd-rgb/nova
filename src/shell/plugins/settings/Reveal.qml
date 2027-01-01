import QtQuick
import qs.Commons
import "SettingsSearch.js" as Search

// Shows what a search's result names on its page: scrolls there and lights
// it a moment. A page shows much of itself only as its commands answer, so
// for a moment it is looked for again, and the page kept at it, as the
// page's height changes, unless the user scrolls. <note> says so where the
// page does not show it.
QtObject {
  id: reveal

  required property Flickable view
  required property Item page
  property string note: ""

  property var target: null
  property string label: ""
  property Item section: null
  // Where the page was scrolled to for it; null once the user scrolls.
  property var at: null

  function show(target, label) {
    stop()
    reveal.target = target
    reveal.label = label
    at = view.contentY
    patience.restart()
    place()
  }

  function stop() {
    if (section) section.found = null
    section = null
    target = null
    note = ""
    patience.stop()
    fading.stop()
  }

  function place() {
    if (!target) return
    Search.layOut(page)
    const hit = Search.targetIn(page, target)
    if (!hit) return
    let row = hit
    let home = hit
    while (home && !(home instanceof Section)) {
      if (home.settingsRow === true) row = home
      home = home.parent
    }
    if (home && !section) {
      section = home
      home.found = row
      fading.restart()
    }
    if (at === null) return
    const y = hit.mapToItem(view.contentItem, 0, 0).y - Style.space(24)
    at = Math.max(0, Math.min(view.contentHeight - view.height, y))
    view.contentY = at
  }

  property Connections moves: Connections {
    target: reveal.target ? reveal.view : null
    function onContentHeightChanged() { Qt.callLater(reveal.place) }
    function onContentYChanged() {
      if (reveal.at !== null && Math.abs(reveal.view.contentY - reveal.at) >= 1) reveal.at = null
    }
  }

  property Timer patience: Timer {
    interval: 1500
    onTriggered: {
      if (!reveal.section) reveal.note = "“" + reveal.label + "” is not here now: it shows only when it applies."
      reveal.target = null
    }
  }

  property Timer fading: Timer {
    interval: Style.motion.beat
    onTriggered: {
      if (reveal.section) reveal.section.found = null
    }
  }
}
