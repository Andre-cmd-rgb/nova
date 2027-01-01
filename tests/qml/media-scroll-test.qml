// platform: wayland
import QtQuick
import Quickshell
import "plugins/services/media" as Media

// The bar's media widget runs a title too long for it past, a frame each
// refresh (and under a fullscreen window, where the bar is out of sight, a
// wakeup each, an animation running), only while it is seen: checked on the
// widget itself, with a bar, a player and its service faked.
//
//   - a title that does not fit runs past while it plays on a bar seen;
//   - once, for it took a third of a processor as long as music played;
//   - the next title runs past too;
//   - it stops under a fullscreen window, and runs again after it;
//   - it stops paused, and with the bar tucked away;
//   - a title that fits never runs.
ShellRoot {
  id: test

  property bool playing: true
  property string title: "A title a little too long for the bar"

  QtObject {
    id: player
    readonly property bool isPlaying: test.playing
    readonly property string trackTitle: test.title
    readonly property string trackArtist: "An artist"
    readonly property string trackAlbum: ""
    readonly property string trackArtUrl: ""
  }

  QtObject {
    id: media
    readonly property var activePlayer: player
    readonly property var listed: []
    function press() { }
  }

  QtObject {
    id: bar
    readonly property var shell: QtObject {
      function serviceFor(id) { return id === "nova.media" ? media : null }
    }
    property bool tucked: false
    readonly property color textColour: "white"
    readonly property bool textFades: true
    readonly property string fontFamily: "sans-serif"
    readonly property int thickness: 30
    readonly property var tip: QtObject {
      function ask() { }
      function withdraw() { }
    }
  }

  Media.BarWidget {
    id: widget
    bar: bar
  }

  function check(what, got, want) {
    console.log((got === want ? "ok   " : "FAIL ") + what + (got === want ? "" : ": got " + got + ", want " + want))
  }

  // Runs <then> once <ready> holds, looking every 50 ms; fails <what> after
  // fifteen seconds.
  function when(ready, what, then) {
    waiter.ready = ready
    waiter.what = what
    waiter.then = then
    waiter.left = 300
    waiter.restart()
  }

  Timer {
    id: waiter
    property var ready: null
    property var then: null
    property string what: ""
    property int left: 0
    interval: 50
    repeat: true
    onTriggered: {
      if (ready()) {
        stop()
        then()
      } else if (--left <= 0) {
        stop()
        test.check(what, false, true)
        test.finish()
      }
    }
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  Component.onCompleted: Qt.callLater(function () {
    when(() => widget.scrolling, "a title that does not fit runs past while it plays", function () {
      test.check("a title that does not fit runs past while it plays", widget.scrolling, true)
      widget.covered = true
      test.check("it stops under a fullscreen window", widget.scrolling, false)
      widget.covered = false
      test.check("it runs again after the fullscreen window", widget.scrolling, true)
      test.playing = false
      test.check("it stops paused", widget.scrolling, false)
      test.playing = true
      bar.tucked = true
      test.check("it stops with the bar tucked away", widget.scrolling, false)
      bar.tucked = false
      when(() => !widget.scrolling, "it runs past once", function () {
        test.title = "The next title, too long for the bar as well"
        when(() => widget.scrolling, "the next title runs past too", function () {
          test.check("the next title runs past too", widget.scrolling, true)
          test.title = "Short"
          when(() => !widget.scrolling, "a title that fits never runs", test.finish)
        })
      })
    })
  })
}
