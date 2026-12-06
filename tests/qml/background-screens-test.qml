// platform: wayland
// scale: 1.6
// stub: bin/nova-theme backgrounds
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "plugins/background"
import "lib"

// The background on screens that really come and go: sway's headless
// outputs, plugged in (create_output) and unplugged as a dock's monitors
// are, one turned off and on again (a laptop's panel as a monitor comes and
// goes), and one rescaled, then rescaled and resized while no desktop is
// shown. After each, every screen's last frame drawn has the picture read
// at that screen's own pixels, and once it is drawn, the picture is let go.
// Sway's own screen is at 1.6 (the P1's panel's), the others at 1, 2 and 4.
//
// So has every frame drawn meanwhile, the one Qt draws as it maps a window
// among them: as a monitor is plugged in, as the panel at 1.6 comes on
// again, as a screen that moved is mapped again where it is, and as one
// rescaled or resized while hidden is shown again (but for a scale changed
// with its points the same, hidden()). And each screen reads its picture
// once for it. Qt reads a picture again for a
// window whose ratio is not the one it was read for (a window made anew has
// the screen's, rounded up, then the compositor's), and the frame it drew as
// it mapped the window had no picture at all (until 12-06): black for the
// length of a read on each monitor plugged in beside the panel, and on the
// panel itself. The panel's picture was read at its scale rounded up, then
// again at 1.6: three reads for one screen.
//
// A window not shown has no size of its own: Quickshell gives the 100x100 it
// starts with. Each screen plugged in read its picture at that before its
// window was shown, a 16:10 picture at 160x100, and drew it so, stretched,
// until the next background (12-06, on the P1's monitor, after each
// replug).
//
// A picture's implicit size is the size it was read at: Qt gives a picture
// that is no SVG a ratio of 1. The picture here is 64x40, which Qt scales up
// as it reads it to cover the screen (PreserveAspectCrop), as it scales a
// 3840x2400 one down.
//
// Each output made here is unplugged before the end, and sway's own is on
// again, so the tests after find sway's one screen as they did (and the
// runner puts them so after a test that fails on the way).
ShellRoot {
  id: test

  // A password login: no boot lock to wait for.
  Component.onCompleted: BootLock.pending = false

  Waiter {
    id: waiter
    seconds: 10
  }

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  function screens() { return (Quickshell.screens || []).length }
  // The output made here.
  function made() {
    const list = Quickshell.screens || []
    for (let i = 0; i < list.length; i++) if (list[i].name !== "HEADLESS-1") return list[i].name
    return ""
  }
  function screenNamed(name) {
    const list = Quickshell.screens || []
    for (let i = 0; i < list.length; i++) if (list[i].name === name) return list[i]
    return null
  }
  function desktops() { return loader.item ? loader.item.desktops.instances : [] }

  // The size a 64x40 picture is read at to cover <w>x<h> pixels.
  function cover(w, h) {
    const r = Math.max(w / 64, h / 40)
    return Math.round(64 * r) + "x" + Math.round(40 * r)
  }
  // Whether frame <f> had the picture read at the window's pixels.
  function good(f) { return f !== null && f.status === Image.Ready && f.read === cover(f.pixels.width, f.pixels.height) }
  function told(f) {
    return f === null ? "none" : (f.status === Image.Ready ? "read at " + f.read : "no picture (status " + f.status + ")")
      + " for " + f.pixels.width + "x" + f.pixels.height + " pixels"
  }

  // Every screen with its desktop, at rest: its frame drawn, its picture let
  // go, the window drawing nothing.
  function rest() {
    const list = frames.instances
    if (list.length === 0 || list.length !== screens() || desktops().length !== screens()) return false
    for (let i = 0; i < list.length; i++) {
      const d = list[i].modelData
      if (!(list[i].drawn && d.visible && d.showing && !d.changing && !d.updatesEnabled
        && String(d.frontImage.source) === "" && String(d.backImage.source) === "")) return false
    }
    return true
  }

  // On every screen, the last frame drawn had the picture read at that
  // screen's pixels; with <every>, so had each frame drawn since the step
  // began, and the screen read its picture once at most.
  function sharp(what, every) {
    const list = frames.instances
    for (let i = 0; i < list.length; i++) {
      const f = list[i].drawn
      const name = list[i].modelData.modelData.name
      check(good(f), what + ": " + name + " draws the picture read at its " + f.pixels.width + "x" + f.pixels.height
        + " pixels (read at " + f.read + ", to cover them " + cover(f.pixels.width, f.pixels.height) + ")")
      if (!every) continue
      const bad = list[i].bad
      check(bad.length === 0, what + ": every frame " + name + " drew had the picture read at its pixels"
        + (bad.length > 0 ? " (" + bad.length + " of " + list[i].count + " did not: " + bad.join("; ") + ")" : ""))
      check(list[i].reads <= 1, what + ": " + name + " read its picture once at most (" + list[i].reads + " times)")
    }
  }

  // Each step's frames and reads, counted anew.
  function fresh() {
    const list = frames.instances
    for (let i = 0; i < list.length; i++) {
      list[i].bad = []
      list[i].count = 0
      list[i].reads = 0
    }
  }

  // Each desktop's frames: what its front slot held as Qt synced each, the
  // last swapped onto the screen, and those swapped since the step began
  // without the picture read at the window's pixels; and the reads its slots
  // began (a picture Qt finds in its cache is ready at once, never read). A
  // desktop made anew (its screen plugged in again) has none until it draws,
  // and its first read may have begun as it was made.
  Variants {
    id: frames
    model: test.desktops()

    QtObject {
      id: frame
      required property var modelData
      property var syncing: null
      property var drawn: null
      property var bad: []
      property int count: 0
      property int reads: 0
      Component.onCompleted: reads = (modelData.frontImage.status === Image.Loading ? 1 : 0)
        + (modelData.backImage.status === Image.Loading ? 1 : 0)
      readonly property Connections watch: Connections {
        target: frame.modelData.contentItem.Window.window
        function onAfterAnimating() {
          const d = frame.modelData
          frame.syncing = {
            status: d.frontImage.status,
            read: d.frontImage.implicitWidth + "x" + d.frontImage.implicitHeight,
            pixels: Qt.size(Math.round(d.width * d.devicePixelRatio), Math.round(d.height * d.devicePixelRatio))
          }
        }
        function onFrameSwapped() {
          frame.drawn = frame.syncing
          frame.count++
          if (!test.good(frame.drawn)) frame.bad = frame.bad.concat([test.told(frame.drawn)])
        }
      }
      readonly property Connections front: Connections {
        target: frame.modelData.frontImage
        function onStatusChanged() { if (frame.modelData.frontImage.status === Image.Loading) frame.reads++ }
      }
      readonly property Connections back: Connections {
        target: frame.modelData.backImage
        function onStatusChanged() { if (frame.modelData.backImage.status === Image.Loading) frame.reads++ }
      }
    }
  }

  LazyLoader {
    id: loader
    Background {}
  }

  // swaymsg <args>, then <then>.
  Process {
    id: sway
    property var after: null
    function run(args, then) {
      after = then
      command = ["sh", "-c", "exec swaymsg " + args + " >/dev/null"]
      running = true
    }
    onExited: function(code) {
      if (code !== 0) {
        test.check(false, "swaymsg " + command[2] + " exited " + code)
        test.finish()
        return
      }
      after()
    }
  }

  // swaymsg <args>, then, once <count> screens are at rest, each checked
  // as <what>, every frame drawn meanwhile with it; then <then>.
  function settle(args, count, what, then) {
    test.fresh()
    sway.run(args, () => waiter.when(() => test.screens() === count && test.rest(), what + ": every screen at rest", () => {
      test.sharp(what, true)
      then()
    }))
  }

  Process {
    id: writer
    running: true
    // A picture, P6, 64x40, grey, and the link to it.
    command: ["sh", "-c", "{ printf 'P6\\n64 40\\n255\\n'; head -c 7680 /dev/zero | tr '\\000' '\\120'; } >\"$HOME/a.ppm\"; mkdir -p \"$HOME/.local/state/nova/current\"; ln -s \"$HOME/a.ppm\" \"$HOME/.local/state/nova/current/background\""]
    onExited: {
      loader.active = true
      // The shell's start, before the link is read, maps each window without
      // a picture: only its last frame is held to it.
      waiter.when(test.rest, "the shell's start: at rest", () => {
        test.sharp("the shell's start", false)
        test.plug(3)
      })
    }
  }

  // A monitor plugged in and unplugged <times> times; the second time it is
  // rescaled to 2 while plugged in, the third rescaled and resized while its
  // desktop is hidden.
  function plug(times) {
    if (times === 0) {
      panel(2)
      return
    }
    settle("create_output", 2, "a monitor plugged in (" + (4 - times) + ")", () => {
      const name = test.made()
      const unplug = () => test.settle("output " + name + " unplug", 1, "unplugged (" + (4 - times) + ")",
        () => test.plug(times - 1))
      if (times === 2) test.settle("output " + name + " scale 2", 2, "the monitor at a scale of 2", unplug)
      else if (times === 1) {
        // Its points the same, at twice the pixels: its desktop learns the
        // new scale only as its window first draws. That frame has the
        // picture read at the old one, and does not count (DrawOnChange's
        // ready): the window draws again with the one read at the new, and
        // stands still only then. So only its last frame is held to it.
        test.hidden("resolution 3840x2160 scale 2", false, d => d.devicePixelRatio === 2,
          "the monitor at 3840x2160 and a scale of 2 while hidden",
          // Half the points: the scale is learnt before the window is shown
          // (Desktop's ratio), and the picture held at the screen's pixels
          // is drawn as it is (no read).
          () => test.hidden("scale 4", true, null, "the monitor at a scale of 4 while hidden",
            // Half the pixels at the same scale: the picture held, read at
            // the old ones, is not drawn (DrawOnChange's ready, at rest
            // read at the screen's size too); the window is shown once the
            // picture is read at the new ones.
            () => test.hidden("resolution 1920x1080", true, null, "the monitor at 1920x1080 at a scale of 4 while hidden",
              unplug)))
      } else unplug()
    })
  }

  // Unlocks the desktops as the screen made here changes size (hidden()):
  // in the same turn, before any of them reads its picture again.
  Connections {
    id: resizes
    target: null
    property var then: null
    function onGeometryChanged() {
      const then = resizes.then
      resizes.target = null
      resizes.then = null
      then()
    }
  }

  // The monitor made changed by `output NAME <args>` while no desktop is
  // shown (the boot's lock, set again here only to hide them; it holds the
  // picture each read for the frame to come), then shown again: once
  // <unlock> is true of its desktop, or else as its screen changes size.
  // Its window is made anew; its frames from then on are held to the
  // picture read at its pixels, and the screen reads it once at most (with
  // <every>), or else its last.
  function hidden(args, every, unlock, what, then) {
    const name = made()
    BootLock.pending = true
    waiter.when(() => {
      const list = test.desktops()
      for (let i = 0; i < list.length; i++) if (list[i].visible) return false
      return list.length === 2
    }, what + ": every desktop hidden", () => {
      const shown = () => {
        test.fresh()
        BootLock.pending = false
        waiter.when(() => test.rest(), what + ": every screen at rest", () => {
          test.sharp(what, every)
          then()
        })
      }
      if (unlock === null) {
        resizes.then = shown
        resizes.target = test.screenNamed(name)
      }
      sway.run("output " + name + " " + args, () => {
        if (unlock === null) return
        const list = test.desktops()
        let desktop = null
        for (let i = 0; i < list.length; i++) if (list[i].modelData.name === name) desktop = list[i]
        waiter.when(() => desktop !== null && unlock(desktop), what + ": its desktop told", shown)
      })
    })
  }

  // Sway's own screen, at 1.6, turned off and on again <times> times beside
  // a monitor, as a laptop's panel is as a monitor comes and goes.
  function panel(times) {
    if (times === 0) {
      settle("output " + made() + " unplug", 1, "the monitor unplugged at the end", finish)
      return
    }
    if (made() === "") {
      settle("create_output", 2, "a monitor beside the panel", () => test.panel(times))
      return
    }
    settle("output HEADLESS-1 disable", 1, "the panel off (" + (3 - times) + ")",
      () => test.settle("output HEADLESS-1 enable", 2, "the panel on again at 1.6 (" + (3 - times) + ")",
        () => test.panel(times - 1)))
  }
}
