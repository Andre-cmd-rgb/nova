import QtQuick

// The one place in a quick menu that the keys and the pointer move together:
// <at>, the name of one of its <stops>, top to bottom. It shows once either
// has moved it.
QtObject {
  id: cursor

  property var stops: []
  property string at: ""
  property bool shown: false
  // The pointer is not listened to, as while the menu's rows move under it.
  property bool still: false

  property string _home: ""
  property int _place: 0

  function on(stop) {
    return shown && at === stop
  }

  function point(stop) {
    if (still) return
    at = stop
    shown = true
  }

  // The first key only shows the cursor.
  function move(by) {
    if (shown) at = stops[Math.max(0, Math.min(stops.length - 1, stops.indexOf(at) + by))] || ""
    shown = true
  }

  // As the menu opens: not shown yet, on <stop> once there is one, and on the
  // first until then.
  function start(stop) {
    _home = stop
    shown = false
    settle()
  }

  // A stop that goes leaves the cursor on the one that takes its place.
  function settle() {
    if (!shown) at = stops.indexOf(_home) >= 0 ? _home : stops[0] || ""
    else if (stops.indexOf(at) < 0) at = stops[Math.min(_place, stops.length - 1)] || ""
  }

  onAtChanged: _place = Math.max(0, stops.indexOf(at))
  onStopsChanged: settle()
}
