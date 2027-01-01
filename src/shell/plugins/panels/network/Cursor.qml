import QtQuick

// The one place lit in a menu, moved by the keys and by the pointer alike:
// <at>, one of <stops>, the names of the menu's places from the top, and
// <aside> when it is on the small button at the end of that row.
QtObject {
  id: cursor

  property var stops: []
  property string at: ""
  property bool aside: false
  // Lit only once a key or the pointer has moved it.
  property bool shown: false
  property int _index: 0

  // A key moved it: the menu scrolls to it.
  signal stepped()

  function on(stop) {
    return shown && !aside && at === stop
  }

  function onAside(stop) {
    return shown && aside && at === stop
  }

  function point(stop, aside) {
    at = stop
    cursor.aside = aside === true
    shown = true
  }

  // The menu opens with the cursor on <stop>, unlit.
  function home(stop) {
    at = stop
    aside = false
    shown = false
  }

  // The first key only lights it. Up and down go a place on; right goes onto
  // the row's button, if it <hasAside>, and left off it.
  function nudge(dx, dy, hasAside) {
    if (stops.length === 0) return
    if (shown && dy !== 0) {
      at = stops[Math.max(0, Math.min(stops.length - 1, _index + dy))]
      aside = false
    } else if (shown) {
      aside = dx > 0 && hasAside
    }
    shown = true
    stepped()
  }

  // Its row gone, it is on the one that took its place.
  function _keep() {
    const index = stops.indexOf(at)
    if (index >= 0) {
      _index = index
    } else if (stops.length > 0) {
      aside = false
      at = stops[Math.min(_index, stops.length - 1)]
    }
  }

  onAtChanged: _keep()
  onStopsChanged: _keep()
}
