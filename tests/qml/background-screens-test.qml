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
// goes), and one rescaled. After each, every screen's last frame drawn has
// the picture read at that screen's own pixels, and once it is drawn, the
// picture is let go. Sway's own screen is at 1.6 (the P1's panel's), the
// others at 1 and 2.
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
// again, so the tests after find sway's one screen as they did.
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
  function desktops() { return loader.item ? loader.item.desktops.instances : [] }

  // The size a 64x40 picture is read at to cover <w>x<h> pixels.
  function cover(w, h) {
    const r = Math.max(w / 64, h / 40)
    return Math.round(64 * r) + "x" + Math.round(40 * r)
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
  // screen's pixels.
  function sharp(what) {
    const list = frames.instances
    for (let i = 0; i < list.length; i++) {
      const f = list[i].drawn
      const name = list[i].modelData.modelData.name
      check(f.status === Image.Ready && f.read === cover(f.pixels.width, f.pixels.height),
        what + ": " + name + " draws the picture read at its " + f.pixels.width + "x" + f.pixels.height
        + " pixels (read at " + f.read + ", to cover them " + cover(f.pixels.width, f.pixels.height) + ")")
    }
  }

  // Each desktop's frames: what its front slot held as Qt synced each, and
  // the last swapped onto the screen. A desktop made anew (its screen plugged
  // in again) has none until it draws.
  Variants {
    id: frames
    model: test.desktops()

    QtObject {
      id: frame
      required property var modelData
      property var syncing: null
      property var drawn: null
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
        function onFrameSwapped() { frame.drawn = frame.syncing }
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
  // as <what>; then <then>.
  function settle(args, count, what, then) {
    sway.run(args, () => waiter.when(() => test.screens() === count && test.rest(), what + ": every screen at rest", () => {
      test.sharp(what)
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
      waiter.when(test.rest, "the shell's start: at rest", () => {
        test.sharp("the shell's start")
        test.plug(3)
      })
    }
  }

  // A monitor plugged in and unplugged <times> times; the second time it is
  // rescaled to 2 while plugged in.
  function plug(times) {
    if (times === 0) {
      panel(2)
      return
    }
    settle("create_output", 2, "a monitor plugged in (" + (4 - times) + ")", () => {
      const unplug = () => test.settle("output " + test.made() + " unplug", 1, "unplugged (" + (4 - times) + ")",
        () => test.plug(times - 1))
      if (times === 2) test.settle("output " + test.made() + " scale 2", 2, "the monitor at a scale of 2", unplug)
      else unplug()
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
