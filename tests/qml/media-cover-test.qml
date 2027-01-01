// platform: wayland
// stub: bin/curl curl
// stub: bin/busctl unmetered
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "plugins/services/media" as Media

// The media card's cover is the file the player names, which may be a pipe:
// opened, it would stall every picture the shell loads, and its quit (a run
// that never ends fails). It is shown from a copy, once made
// (Commons/Pictures.qml), and a pipe gets none; nor is an icon's name that
// climbs out of the theme looked up. A cover at an https address is fetched
// into a copy (by curl, faked here: tests/qml/stubs/curl), once an address,
// and shown when it is a picture; Qt never loads the address, and one at an
// http address is not fetched at all. With the menu closed none is asked for.
// Checked on the widget itself, with a bar, a player and its service faked.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property string pipe: home + "/sent/cover.png"
  readonly property string photo: home + "/sent/photo.svg"
  readonly property string svg: Quickshell.env("TEST_PLUGINS") + "/../../../icons/hicolor/scalable/apps/nova-calculator.svg"
  readonly property string copies: "file://" + Quickshell.env("XDG_RUNTIME_DIR") + "/nova/pictures/"
  // A PNG of one pixel.
  readonly property string png: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="

  property string art: ""
  property int track: 1

  QtObject {
    id: player
    readonly property bool isPlaying: true
    readonly property string trackTitle: "A title"
    readonly property string trackArtist: "An artist"
    readonly property string trackAlbum: ""
    readonly property string trackArtUrl: test.art
    readonly property int uniqueId: test.track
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
    property var popup: null
    property var buttons: []
    function claimPopup(key, open) { popup = open ? key : null }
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

  // A picture of the test's own, loaded after the pipe was named: Qt loads
  // one picture at a time, so it would wait behind a pipe opened.
  Image {
    id: after
    asynchronous: true
  }

  // The card's cover: the widget's one cropped picture, in its card.
  function cover() {
    const seen = new Set()
    const look = object => {
      if (!object || seen.has(object)) return null
      seen.add(object)
      if (object.fillMode === Image.PreserveAspectCrop && object.sourceSize !== undefined) return object
      const inside = [].concat(Array.from(object.data || []), object.contentItem ? [object.contentItem] : [])
      for (const one of inside) {
        const found = look(one)
        if (found) return found
      }
      return null
    }
    return look(widget)
  }

  // Whether Pictures has answered for <path>.
  function answered(path) {
    return Object.keys(Pictures.made).some(key => key.split("\n")[1] === path)
  }

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  // <then> once <ready> holds, looked at every 50 ms; <what> fails after 5 s.
  function when(ready, what, then) {
    waiter.ready = ready
    waiter.what = what
    waiter.then = then
    waiter.left = 100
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
        test.check(false, what)
        test.end()
      }
    }
  }

  // A pipe and a picture where a player would put them, and a picture and
  // a page that is none on the web as the faked curl serves them; and a
  // PNG of 256 by 256 in both places.
  Process {
    id: setup
    command: ["sh", "-c", 'mkdir -p "$1" "$5" && mkfifo "$2" && cp "$3" "$4" && echo "$6" | base64 -d >"$5/cover.png" && echo "<html>" >"$5/page.png"'
      + ' && vips black "$1/big.png" 256 256 && cp "$1/big.png" "$5/big.png"',
      "sh", test.home + "/sent", test.pipe, test.svg, test.photo, test.home + "/web", test.png]
    onExited: code => test.made(code)
  }
  // The addresses curl was asked for.
  FileView { id: asked; path: test.home + "/web/asked"; blockAllReads: true; printErrors: false }
  function fetched() {
    asked.reload()
    return String(asked.text() || "").split("\n").filter(Boolean)
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(() => { setup.running = true })

  function made(code) {
    check(code === 0 && cover() !== null, "a pipe and a picture where a player put them, and the card's cover")
    art = "https://1.1.1.1/closed.png"
    check(Object.keys(Pictures.asked).length === 0 && String(cover().source) === "", "no cover is asked for while the menu is closed")
    art = "file://" + pipe
    widget.open()
    check(String(cover().source) === "", "a cover is not shown before its copy is made")
    when(() => answered(pipe), "the pipe is answered for", piped)
  }

  function piped() {
    check(String(cover().source) === "" && cover().status === Image.Null, "a pipe as the cover gets no copy, and is never opened")
    after.source = "file://" + photo
    when(() => after.status === Image.Ready, "a picture loaded after it still loads", () => {
      check(true, "  and a picture loaded after it still loads")
      art = "file://" + photo
      track = 2
      when(() => cover().status === Image.Ready, "a cover file is shown", shown)
    })
  }

  property string firstCopy: ""

  function shown() {
    firstCopy = String(cover().source)
    check(firstCopy.startsWith(copies), "a cover file is shown from its copy, not from where the player put it")
    art = "image://icon/" + "../".repeat(16) + pipe.slice(1, -".png".length)
    check(String(cover().source) === "", "an icon's name that climbs out of the theme is not looked up")
    art = "file://" + photo
    track = 4
    check(String(cover().source) === "", "the next track's cover, under the same name, is copied anew")
    when(() => cover().status === Image.Ready, "the next track's cover is shown", () => {
      check(String(cover().source) !== firstCopy, "  and shown from its own copy")
      track = 2
      check(String(cover().source) === firstCopy, "a track's cover asked for again is the copy made")
      web()
    })
  }

  property string webCopy: ""

  function web() {
    art = "http://1.1.1.1/cover.png"
    track = 5
    check(String(cover().source) === "", "a cover at an http address is not shown")
    art = "https://1.1.1.1/cover.png"
    track = 6
    check(String(cover().source) === "", "a cover at an https address is not loaded before its copy is made")
    when(() => cover().status === Image.Ready, "a cover at an https address is shown", () => {
      webCopy = String(cover().source)
      check(webCopy.startsWith(copies), "a cover at an https address is shown from its copy, never from the address")
      track = 7
      check(String(cover().source) === webCopy, "  and the next track's at the same address is the copy made")
      art = "https://1.1.1.1/page.png"
      track = 8
      when(() => answered(art), "the page is answered for", () => {
        check(String(cover().source) === "" && cover().status === Image.Null, "an address that gives no picture shows nothing")
        check(JSON.stringify(fetched()) === JSON.stringify(["https://1.1.1.1/cover.png", "https://1.1.1.1/page.png"]),
          "each https address is fetched once, and the http one never (" + fetched().join(" ") + ")")
        bigCovers()
      })
    })
  }

  // A cover of 256 px a side, as a file and at an https address, for a
  // cover of 60: shown from a copy drawn no larger than the cover's pixels.
  // The probe has no sourceSize, so that its size is the copy's own.
  property Item probeStage: Item {
    Image { id: probe }
  }
  function drawnSmaller(what, then) {
    when(() => cover().status === Image.Ready && answered(art.replace(/^file:\/\//, "")), what + " is shown", () => {
      probe.source = cover().source
      when(() => probe.status === Image.Ready, what + "'s copy loads", () => {
        const room = Math.ceil(Math.max(cover().width, cover().height))
        check(String(cover().source).startsWith(copies) && probe.implicitWidth === room && probe.implicitHeight === room,
          what + " past twice the cover's pixels is shown from a copy drawn no larger (" + probe.implicitWidth + " by " + probe.implicitHeight
            + " for " + room + ")")
        probe.source = ""
        then()
      })
    })
  }
  function bigCovers() {
    art = "file://" + home + "/sent/big.png"
    track = 9
    drawnSmaller("a cover file", () => {
      art = "https://1.1.1.1/big.png"
      track = 10
      drawnSmaller("a cover at an https address", end)
    })
  }

  // A pipe opened would hold the quit, and the run would never end.
  function end() {
    console.log("DONE")
    Qt.quit()
  }
}
