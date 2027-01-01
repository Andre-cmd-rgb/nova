// platform: wayland
// scale: 1.6
// stub: bin/nova-theme backgrounds
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "lib"
import "plugins/background"

// The desktop's background (plugins/background) on sway's headless screens:
// every frame drawn has a picture, and the last has it read at the screen's
// own pixels; at rest the picture is let go and the window draws nothing. A
// change fades in, a theme's colours with it; a screen plugged in has the
// picture in its first frame; a screen may have its own, until one is chosen
// for all.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property var background: loader.item
  readonly property var ipc: background ? Array.from(background.data).find(part => part && part.target === "background") : null
  property string plugged: ""

  // A password login: no boot lock to wait for.
  Component.onCompleted: BootLock.pending = false

  // As in the shell: the desktop alone, still, would stop every timer.
  AnimationClock { }

  Waiter {
    id: waiter
    seconds: 6
  }

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }
  function trace(what, d) {
    console.log("ok   trace " + Date.now() % 100000 + " " + what + " " + [d.modelData.name, String(d.under.source).slice(-10), "status " + d.under.status,
      d.under.implicitWidth, d.under.sourceSize, "shown " + String(d.shown).slice(-10), "in " + String(d.incoming).slice(-10), "needed " + d.needed + " " + d.wanted + " " + d.pictured, "still " + d.drawing.still, "ready " + d.drawing.ready, "dirty " + d.drawing.dirty,
      "owed " + d.drawing.owed + " of " + d.drawing.syncs + " " + d.drawing.swaps, "on " + d.updatesEnabled].join(", "))
  }
  function path(name) { return home + "/" + name + ".ppm" }
  function desktopOn(name) { return background.desktops.instances.find(d => d.modelData.name === name) }
  function framesOn(name) { return frames.instances.find(f => f.modelData.modelData.name === name) }

  // The size a 64x40 picture is read at to cover <pixels>.
  function cover(pixels) {
    const by = Math.max(pixels.width / 64, pixels.height / 40)
    return Math.round(64 * by) + "x" + Math.round(40 * by)
  }

  // Every screen's frame drawn, its pictures let go, its window still.
  function rest() {
    const list = frames.instances
    return list.length === Quickshell.screens.length && list.every(f => {
      const d = f.modelData
      return f.drawn && d.visible && !d.fading && !d.needed && !d.updatesEnabled
        && String(d.under.source) === "" && String(d.over.source) === ""
    })
  }

  // At rest, each screen shows the picture <names> has for it (or for "*").
  function shows(names, what) {
    for (const f of frames.instances) {
      const name = f.modelData.modelData.name
      const wanted = names[name] || names["*"]
      check(f.drawn.source.includes("/" + wanted + ".ppm"), what + ": " + name + " shows " + wanted + " (" + f.drawn.source + ")")
      check(f.drawn.read === f.drawn.covers, what + ": read at the screen's own pixels (" + f.drawn.read + ", to cover them "
        + f.drawn.covers + ")")
      check(f.bare === 0, what + ": no frame without a picture (" + f.bare + " of " + f.count + ")")
    }
  }

  function settled(what, names, then) {
    waiter.when(() => rest() && (names === null || frames.instances.every(f =>
      f.drawn.source.includes("/" + (names[f.modelData.modelData.name] || names["*"]) + ".ppm"))), what + ": at rest", () => {
      if (names) shows(names, what)
      then()
    })
  }

  // What each desktop's window drew: the picture under, as Qt synced it into
  // the last frame swapped.
  Variants {
    id: frames
    model: loader.item ? loader.item.desktops.instances : []

    QtObject {
      id: frame
      required property var modelData
      property var syncing: null
      property var drawn: null
      property int bare: 0
      property int count: 0
      property int held: 0
      readonly property Connections watch: Connections {
        target: frame.modelData.contentItem.Window.window
        readonly property Connections gate: Connections {
          target: frame.modelData.drawing
          function onDirtyChanged() { test.trace("dirty", frame.modelData) }
          function onReadyChanged() { test.trace("ready", frame.modelData) }
        }
        readonly property Connections desk: Connections {
          target: frame.modelData
          function onNeededChanged() { test.trace("needed", frame.modelData) }
          function onShownChanged() { test.trace("shown", frame.modelData) }
          function onVisibleChanged() { test.trace("visible", frame.modelData) }
        }
        function onAfterAnimating() {
          const d = frame.modelData
          test.trace("sync", d)
          frame.syncing = {
            source: String(d.under.source),
            read: d.under.implicitWidth + "x" + d.under.implicitHeight,
            covers: test.cover(d.pixels),
            pictured: d.under.implicitWidth > 0
          }
          frame.held = Math.max(frame.held, [d.under, d.over].filter(image => String(image.source) !== "").length)
        }
        function onFrameSwapped() {
          test.trace("swap", frame.modelData)
          frame.drawn = frame.syncing
          frame.count++
          if (!frame.drawn.pictured) frame.bare++
        }
      }
    }
  }

  LazyLoader {
    id: loader
    Background {}
  }

  Process {
    id: sway
    property var then: null
    function run(args, then) {
      sway.then = then
      command = ["sh", "-c", "exec swaymsg " + args + " >/dev/null"]
      running = true
    }
    onExited: code => {
      if (code === 0) return then()
      test.check(false, command[2] + " exited " + code)
      test.finish()
    }
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  // Three pictures, grey to white, and the link to the first.
  Process {
    running: true
    command: ["sh", "-c", "for p in a:120 b:377 c:200; do { printf 'P6\\n64 40\\n255\\n'; head -c 7680 /dev/zero | tr '\\000' \"\\\\${p#*:}\"; } >\"$HOME/${p%:*}.ppm\"; done; mkdir -p \"$HOME/.local/state/nova/current\"; ln -s \"$HOME/a.ppm\" \"$HOME/.local/state/nova/current/background\""]
    onExited: {
      loader.active = true
      test.settled("the shell's start", { "*": "a" }, test.changed)
    }
  }

  function changed() {
    const first = frames.instances[0]
    first.held = 0
    ipc.set(path("b"))
    settled("a change", { "*": "b" }, () => {
      check(first.held === 2, "a change holds the old picture and the new one, no more (" + first.held + ")")
      check(first.modelData.fade.duration > 0 && first.modelData.fade.duration < 400, "a change takes less than 400 ms")
      themed()
    })
  }

  // The theme's colours come as its picture starts to, not before; at once
  // when the picture is the same.
  function themed() {
    const before = String(Commons.Color.background)
    const colors = hue => Qt.btoa(Array.from("background = \"" + hue + "\"\nforeground = \"#ffffff\"\n", letter => letter.charCodeAt(0)))
    ipc.themeTransition("", path("c"), "", colors("#102030"), "")
    check(String(Commons.Color.background) === before, "a theme's colours wait for its picture")
    waiter.when(() => String(Commons.Color.background) === "#102030", "a theme's colours come", () => {
      check(desktopOn("HEADLESS-1").fading, "a theme's colours come as its picture starts to")
      settled("a theme's picture", { "*": "c" }, () => {
        ipc.themeTransition("", path("c"), "", colors("#203040"), "")
        check(String(Commons.Color.background) === "#203040", "with the same picture, they come at once")
        settled("the same picture", { "*": "c" }, hidden)
      })
    })
  }

  // The window mapped again, as when its screen moves.
  function hidden() {
    BootLock.pending = true
    waiter.when(() => !desktopOn("HEADLESS-1").visible, "hidden", () => {
      framesOn("HEADLESS-1").drawn = null
      BootLock.pending = false
      settled("shown again", { "*": "c" }, plug)
    })
  }

  function plug() {
    sway.run("create_output", () => waiter.when(() => Quickshell.screens.length === 2, "a screen plugged in", () => {
      plugged = Quickshell.screens.find(s => s.name !== "HEADLESS-1").name
      settled("a screen plugged in", { "*": "c" }, own)
    }))
  }

  function own() {
    const screen = desktopOn(plugged).modelData
    background.setOwn(screen, path("a"))
    settled("a screen's own picture", { "*": "c", [plugged]: "a" }, () => {
      kept.reload()
      check(JSON.parse(kept.text())[background.keyOf(screen)] === path("a"), "a screen's own picture is kept for the next start")
      background.setOwn(screen, "")
      settled("the others' again", { "*": "c" }, () => {
        background.setOwn(screen, path("a"))
        ipc.set(path("b"))
        settled("one chosen for all", { "*": "b" }, unplug)
      })
    })
  }

  FileView {
    id: kept
    path: test.home + "/.local/state/nova/screen-backgrounds.json"
    blockAllReads: true
    printErrors: false
  }

  function unplug() {
    sway.run("output " + plugged + " unplug", () => settled("a screen unplugged", { "*": "b" }, finish))
  }
}
