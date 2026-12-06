// platform: wayland
// stub: bin/nova-theme backgrounds
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "plugins/background"

// The desktop's background (plugins/background) and what it costs: each
// picture read at the screen's own pixels; none kept once the window's
// frame is on screen (the window keeps that buffer); a change reads the old
// picture and the new one once each, never more than two at a time; and no
// frame is drawn without its picture: those of a change, one drawn again at
// rest, and the one Qt draws as the window is mapped again, which waits for
// the picture. With pictures and the background link written here.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  property int step: 0
  property int waited: 0
  // The most pictures held at once, and the frames synced without one.
  property int most: 0
  property int bare: 0
  property bool syncedBare: false
  property int reads: 0
  property int mappedFrames: 0
  readonly property var desktop: loader.item ? loader.item.desktops.instances[0] || null : null

  // A password login: no boot lock to wait for.
  Component.onCompleted: BootLock.pending = false

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function path(name) {
    return home + "/" + name + ".ppm"
  }

  function held() {
    const d = desktop
    return d ? [d.frontImage, d.backImage].filter(i => String(i.source) !== "").length : 0
  }

  // At rest: the picture drawn and let go, the window drawing nothing.
  function rest() {
    const d = desktop
    return !!d && d.visible && d.showing && !d.changing && held() === 0 && !d.updatesEnabled
  }

  // Each frame, as Qt syncs it: the picture in front is there. The first
  // after the window is mapped again too, which Qt draws whether its updates
  // are on or not (not the very first, before the window had a size to read
  // its picture at).
  property bool mappedOnce: false
  Connections {
    target: test.desktop ? test.desktop.contentItem.Window.window : null
    function onAfterAnimating() {
      test.syncedBare = (test.mappedFrames > 0 || test.mappedOnce) && test.desktop.frontImage.status !== Image.Ready
    }
    function onFrameSwapped() {
      if (test.syncedBare) test.bare++
      test.mappedFrames++
    }
  }

  Connections {
    target: test.desktop
    function onVisibleChanged() {
      if (!target.visible && test.mappedFrames > 0) test.mappedOnce = true
      test.mappedFrames = 0
    }
    // A picture given to a slot to read.
    function onUrlAChanged() { if (String(target.urlA) !== "") test.reads++ }
    function onUrlBChanged() { if (String(target.urlB) !== "") test.reads++ }
  }

  LazyLoader {
    id: loader
    Background {}
  }

  Process {
    id: writer
    running: true
    // Two pictures, P6, 64x40, grey and white, and the link to the first.
    command: ["sh", "-c", "{ printf 'P6\\n64 40\\n255\\n'; head -c 7680 /dev/zero | tr '\\000' '\\120'; } >\"$HOME/a.ppm\"; { printf 'P6\\n64 40\\n255\\n'; head -c 7680 /dev/zero | tr '\\000' '\\377'; } >\"$HOME/b.ppm\"; mkdir -p \"$HOME/.local/state/nova/current\"; ln -s \"$HOME/a.ppm\" \"$HOME/.local/state/nova/current/background\""]
    onExited: {
      loader.active = true
      test.step = 1
    }
  }

  Timer {
    interval: 20
    repeat: true
    running: test.step > 0
    onTriggered: {
      const bg = loader.item
      const d = test.desktop
      test.most = Math.max(test.most, test.held())
      test.waited++
      if (test.waited > 500) {
        check(false, "step " + test.step + " done in 10 s")
        test.step = 0
        console.log("DONE")
        Qt.quit()
        return
      }
      switch (test.step) {
      case 1:
        // The link read, its picture drawn and let go.
        if (!test.rest()) return
        check(d.frontImage.sourceSize.width === Math.round(d.width * d.devicePixelRatio)
          && d.frontImage.sourceSize.height === Math.round(d.height * d.devicePixelRatio)
          && d.width > 0, "a picture is read at the screen's own pixels")
        check(test.held() === 0 && !d.updatesEnabled,
          "once its frame is on screen, the picture is let go, and the window draws nothing more")
        test.most = 0
        test.reads = 0
        bg.bring("", test.path("b"), "", false, false)
        test.waited = 0
        test.step = 2
        break
      case 2:
        // The band in, its pictures let go.
        if (!(bg.progress >= 1 && !bg.incoming && test.rest())) return
        check(test.reads === 2 && test.most === 2, "a change reads the old picture and the new one once each, and holds"
          + " no more than those two (" + test.reads + " read, " + test.most + " held)")
        check(String(bg.shown) === test.path("b"), "and once it is in, lets them go")
        // A frame needed again at rest: the picture is read again for it.
        bg.serial++
        bg.show(bg.shown)
        test.waited = 0
        test.step = 3
        break
      case 3:
        if (!(test.waited > 5 && test.rest())) return
        // The window hidden and shown again, as when its screen moves.
        BootLock.pending = true
        test.waited = 0
        test.step = 4
        break
      case 4:
        if (d.visible) return
        BootLock.pending = false
        test.waited = 0
        test.step = 5
        break
      case 5:
        if (!test.rest()) return
        check(test.bare === 0, "no frame is drawn without its picture (" + test.bare + " were)")
        test.step = 0
        console.log("DONE")
        Qt.quit()
        break
      }
    }
  }
}
