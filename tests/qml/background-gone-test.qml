// platform: wayland
// stub: bin/nova-theme backgrounds
// warns: Cannot open
// warns: Cannot set file position
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "plugins/background"

// A picture the desktop cannot read never holds it up, nor leaves a frame
// without a picture (plugins/background): the old one under a change
// deleted (a copy made anew prunes the one it replaces, a cache is
// emptied), the new one still comes in; the one shown deleted at rest, a
// frame needed again shows what the link names now. After review55's
// test, of a copy pruned with the background kept let go at rest. And
// one that is never read (a pipe no one writes, a mount that hangs) still
// has the window mapped again a second after it is shown, rather than no
// desktop at all; read at last, it is drawn.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  property int step: 0
  property int waited: 0
  property int bare: 0
  property bool syncedBare: false
  // A frame drawn with the pipe's picture, read at last, in front.
  property bool syncedPipe: false
  property bool drewPipe: false
  property int mappedFrames: 0
  property real shownAt: 0
  readonly property var desktop: loader.item ? loader.item.desktops.instances[0] || null : null

  // A password login: no boot lock to wait for.
  Component.onCompleted: BootLock.pending = false

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function path(name) {
    return home + "/" + name + ".ppm"
  }

  // At rest: the picture drawn and let go, the window drawing nothing.
  function rest() {
    const d = desktop
    return !!d && d.visible && d.showing && !d.changing && String(d.frontImage.source) === ""
      && String(d.backImage.source) === "" && !d.updatesEnabled
  }

  // Each frame after the first, as Qt syncs it: the picture in front is there.
  Connections {
    target: test.desktop ? test.desktop.contentItem.Window.window : null
    function onAfterAnimating() {
      const front = test.desktop.frontImage
      test.syncedBare = test.mappedFrames > 0 && front.status !== Image.Ready
      test.syncedPipe = front.status === Image.Ready && String(front.source).indexOf("/d.ppm?") >= 0
    }
    function onFrameSwapped() {
      if (test.syncedBare) test.bare++
      if (test.syncedPipe) test.drewPipe = true
      test.mappedFrames++
    }
  }

  LazyLoader {
    id: loader
    Background {}
  }

  Process {
    id: writer
    running: true
    // Three pictures, P6, 64x40, and the link to the first.
    command: ["sh", "-c", "for p in a:120 b:377 c:200; do { printf 'P6\\n64 40\\n255\\n'; head -c 7680 /dev/zero | tr '\\000' \"\\\\${p#*:}\"; } >\"$HOME/${p%:*}.ppm\"; done; mkdir -p \"$HOME/.local/state/nova/current\"; ln -s \"$HOME/a.ppm\" \"$HOME/.local/state/nova/current/background\""]
    onExited: {
      loader.active = true
      test.step = 1
    }
  }

  Process {
    id: shell
  }

  Timer {
    interval: 20
    repeat: true
    running: test.step > 0
    onTriggered: {
      const bg = loader.item
      const d = test.desktop
      test.waited++
      if (test.waited > 500) {
        check(false, "step " + test.step + " done in 10 s (progress " + (bg ? bg.progress : -1)
          + ", incoming '" + (bg ? bg.incoming : "") + "', shown '" + (bg ? bg.shown : "")
          + "', front status " + (d ? d.frontImage.status : -1) + ", back status " + (d ? d.backImage.status : -1) + ")")
        test.step = 0
        console.log("DONE")
        Qt.quit()
        return
      }
      switch (test.step) {
      case 1:
        // a.ppm shown and let go, as at rest; then removed.
        if (!test.rest()) return
        shell.command = ["rm", "-f", test.path("a")]
        shell.running = true
        test.waited = 0
        test.step = 2
        break
      case 2:
        if (shell.running) return
        // The new copy set: background set <the new copy>.
        bg.bring("", test.path("b"), test.path("b"), false, false)
        test.waited = 0
        test.step = 3
        break
      case 3:
        if (!(bg.progress >= 1 && !bg.incoming && test.rest())) return
        check(String(bg.shown) === test.path("b"), "with the old picture gone, the new one still comes in")
        // At rest, b.ppm removed and the link moved to c.ppm.
        shell.command = ["sh", "-c", "rm -f \"$HOME/b.ppm\" && ln -sfn \"$HOME/c.ppm\" \"$HOME/.local/state/nova/current/background\""]
        shell.running = true
        test.waited = 0
        test.step = 4
        break
      case 4:
        if (shell.running) return
        // A frame needed again at rest: the picture shown is read again.
        bg.serial++
        bg.show(bg.shown)
        test.waited = 0
        test.step = 5
        break
      case 5:
        if (!(String(bg.shown) === test.path("c") && test.rest())) return
        check(true, "with the picture shown gone, the one the link names comes in its place")
        check(test.bare === 0, "no frame is drawn without its picture (" + test.bare + " were)")
        shell.command = ["mkfifo", test.path("d")]
        shell.running = true
        test.waited = 0
        test.step = 6
        break
      case 6:
        if (shell.running) return
        // A pipe as the background, which no one writes: its read hangs.
        bg.bring("", test.path("d"), test.path("d"), true, true)
        // The window hidden and shown again, as when its screen moves.
        BootLock.pending = true
        test.waited = 0
        test.step = 7
        break
      case 7:
        if (d.visible) return
        BootLock.pending = false
        test.shownAt = Date.now()
        test.waited = 0
        test.step = 8
        break
      case 8:
        if (!d.visible) return
        check(Date.now() - test.shownAt >= 900 && d.frontImage.status !== Image.Ready,
          "a picture never read still has the window mapped, a second after it is shown ("
          + (Date.now() - test.shownAt) + " ms)")
        // Written at last: read, and drawn.
        shell.command = ["sh", "-c", "{ printf 'P6\\n64 40\\n255\\n'; head -c 7680 /dev/zero; } >\"$HOME/d.ppm\""]
        shell.running = true
        test.waited = 0
        test.step = 9
        break
      case 9:
        // Drawn, or at rest without having been: the second fails.
        if (!(test.drewPipe || test.rest())) return
        check(test.drewPipe, "and once it is read, it is drawn in a frame")
        test.step = 0
        console.log("DONE")
        Qt.quit()
        break
      }
    }
  }
}
