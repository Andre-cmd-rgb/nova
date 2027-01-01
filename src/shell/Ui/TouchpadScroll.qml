import QtQuick

// What everything that scrolls has: the bar at its edge (ScrollThumb), and a
// touchpad that scrolls <flickable> as GTK does, the delta times the view's size
// to the power 2/3 over 10, gliding on from the lift and stopping at the ends.
// Qt moves a view by the bare delta, a crawl under Nova's touchpad factor, and
// stops dead. A mouse wheel's notch is left to Qt.
//
// Over a list it takes the touchpad before the rows, and lets clicks and hovers
// through; under a page (z: -1) a slider on it keeps the wheel; over a view that
// moves across (across: true) it leaves swipes up and down to the page.
MouseArea {
  id: root

  property Flickable flickable: null
  property bool across: false

  // The user is moving the view.
  signal took()

  acceptedButtons: Qt.NoButton
  // The last tenth of a second of movement, which the glide carries on.
  property var recent: []
  // "", until the swipe has gone far enough to tell, then "across" or "down".
  property string swipe: ""
  property real swipeAlong: 0
  property real swipeAside: 0

  // Declared inside the view it covers the view, not its rows.
  Component.onCompleted: {
    if (!flickable) return
    if (parent === flickable.contentItem) parent = flickable
    if (parent === flickable) anchors.fill = flickable
    flickable.boundsBehavior = Flickable.StopAtBounds
  }

  // What the view moved is kept for the glide, not what the fingers asked:
  // nothing glides on from fingers pushing at an end.
  function scrollBy(delta, now) {
    var view = root.flickable
    if (!view) return
    var d = delta * Math.pow(across ? view.width : view.height, 2 / 3) / 10
    var was = across ? view.contentX : view.contentY
    view.cancelFlick()
    if (across) {
      var left = view.originX - view.leftMargin
      var right = view.originX + view.contentWidth + view.rightMargin - view.width
      view.contentX = Math.max(left, Math.min(right, was - d))
    } else {
      var top = view.originY - view.topMargin
      var bottom = view.originY + view.contentHeight + view.bottomMargin - view.height
      view.contentY = Math.max(top, Math.min(bottom, was - d))
    }
    var moved = was - (across ? view.contentX : view.contentY)
    recent = recent.filter(function (s) { return now - s.t < 100 }).concat([{ t: now, d: moved }])
  }

  // A wheel's notches have neither pixels nor phases. Pixels alone will not do:
  // a slow scroll has many events of 0 pixels.
  function isTouchpad(dx, dy, phase) {
    return dx !== 0 || dy !== 0 || phase !== Qt.NoScrollPhase
  }

  // Whether a wheel event at <now> ms is taken, a touchpad's of 0 pixels too.
  function take(dx, dy, phase, now) {
    if (!root.flickable || !isTouchpad(dx, dy, phase)) return false
    // Fingers back on the touchpad hold a glide where it is.
    if (phase === Qt.ScrollBegin) {
      root.flickable.cancelFlick()
      recent = []
      swipe = ""
      swipeAlong = 0
      swipeAside = 0
      if (across) return false
    }
    if (across && !goesAcross(dx, dy, phase)) {
      if (phase === Qt.ScrollEnd) swipe = ""
      return false
    }
    root.took()
    var delta = across ? dx : dy
    if (delta !== 0) scrollBy(delta, now)
    if (phase === Qt.ScrollEnd) {
      glide.stop()
      release(now)
      swipe = ""
    } else if (phase === Qt.NoScrollPhase) {
      glide.restart()
    }
    return true
  }

  // Told by the first few pixels; without phases, by the event itself.
  function goesAcross(dx, dy, phase) {
    if (phase === Qt.NoScrollPhase) return Math.abs(dx) > Math.abs(dy)
    if (swipe === "") {
      swipeAlong += Math.abs(dx)
      swipeAside += Math.abs(dy)
      if (swipeAlong + swipeAside >= 4) swipe = swipeAlong > swipeAside ? "across" : "down"
    }
    return swipe === "across"
  }

  // Glides on, unless the fingers rested before they lifted.
  function release(now) {
    var r = recent
    recent = []
    if (r.length < 2 || !root.flickable || now - r[r.length - 1].t > 100) return
    var moved = 0
    for (var i = 1; i < r.length; i++) moved += r[i].d
    if (moved === 0) return
    var speed = moved / Math.max(0.016, (r[r.length - 1].t - r[0].t) / 1000)
    if (across) root.flickable.flick(speed, 0)
    else root.flickable.flick(0, speed)
  }

  onWheel: function (wheel) {
    wheel.accepted = root.take(wheel.pixelDelta.x, wheel.pixelDelta.y, wheel.phase, Date.now())
  }

  ScrollThumb { view: root.across ? null : root.flickable }

  // Without phases, no event for this long is a lift.
  Timer {
    id: glide
    interval: 50
    onTriggered: {
      var r = root.recent
      if (r.length > 0) root.release(r[r.length - 1].t + interval)
    }
  }
}
