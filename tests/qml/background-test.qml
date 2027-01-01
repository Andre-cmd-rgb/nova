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
// change fades in, a theme's colours at once; a screen plugged in has the
// picture in its first frame; a screen may have its own, until one is chosen
// for all.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property var background: loader.item
  property var ipc: null
  property string plugged: ""

  // As in the shell: the desktop alone, still, would stop every timer.
  AnimationClock { }

  Waiter {
    id: waiter
    seconds: 6
    // Longer than a change, so that one more after it is seen.
    beatLooks: 9
  }

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }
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
    waiter.when(() => rest() && frames.instances.every(f =>
      f.drawn.source.includes("/" + (names[f.modelData.modelData.name] || names["*"]) + ".ppm")), what + ": at rest", () =>
      waiter.stays(rest, what + ": and it stays so", () => {
        shows(names, what)
        then()
      }))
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
        function onAfterAnimating() {
          const d = frame.modelData
          frame.syncing = {
            source: String(d.under.source),
            read: d.under.implicitWidth + "x" + d.under.implicitHeight,
            covers: test.cover(d.pixels),
            pictured: d.under.implicitWidth > 0
          }
          frame.held = Math.max(frame.held, [d.under, d.over].filter(image => String(image.source) !== "").length)
        }
        function onFrameSwapped() {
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

  // What the bar waits for as the shell starts (shell.qml).
  property int ups: 0
  Connections {
    target: loader.item
    function onUpChanged() {
      if (!test.background.up) return
      test.ups++
      // Read again at its screen's scale as the window comes, it keeps the one it has.
      if (test.ups === 1) test.check(test.background.desktops.instances.every(d => d.under.implicitWidth > 0), "the desktop is up once its picture is read")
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
    check(background.up, "  and says so")
    const first = frames.instances[0]
    first.held = 0
    ipc = Array.from(background.data).find(part => part && part.target === "background")
    ipc.set(path("b"))
    check(background.reading, "a change is not to be seen before its picture is read")
    settled("a change", { "*": "b" }, () => {
      check(!background.reading, "  and then it is")
      check(first.held === 2, "a change holds the old picture and the new one, no more (" + first.held + ")")
      check(first.modelData.fade.duration > 0 && first.modelData.fade.duration < 400, "a change takes less than 400 ms")
      themed()
    })
  }

  // A theme's colours come at once, whether or not its picture changes.
  function themed() {
    const themeWith = hue => {
      const colors = Array.from("background = \"" + hue + "\"\nforeground = \"#ffffff\"\n", letter => letter.charCodeAt(0))
      ipc.themeTransition("", path("c"), "", Qt.btoa(colors), "")
      check(String(Commons.Color.background) === hue, "a theme's colours come at once: " + hue)
    }
    themeWith("#102030")
    settled("a theme's picture", { "*": "c" }, () => {
      themeWith("#203040")
      settled("the same picture", { "*": "c" }, hidden)
    })
  }

  // The window mapped again, as its screen moves.
  property bool unmapped: false
  function hidden() {
    const desktop = desktopOn("HEADLESS-1")
    desktop.visibleChanged.connect(() => {
      if (desktop.visible) return
      framesOn("HEADLESS-1").drawn = null
      unmapped = true
    })
    sway.run("output HEADLESS-1 position 100 0", () => waiter.when(() => unmapped, "its screen moved, hidden", () =>
      settled("shown again", { "*": "c" }, plug)))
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
        settled("one chosen for all", { "*": "b" }, () => {
          const before = String(background.picture)
          ipc.set(path("b"))
          check(String(background.picture) !== before, "the same file chosen again is read again: it may hold another picture")
          settled("the same file", { "*": "b" }, unplug)
        })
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
    // The screen back where it was: the tests after this one take pictures.
    sway.run("output " + plugged + " unplug", () => settled("a screen unplugged", { "*": "b" }, () =>
      sway.run("output HEADLESS-1 position 0 0", finish)))
  }
}
