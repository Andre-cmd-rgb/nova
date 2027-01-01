// platform: wayland
// stub: bin/nova-theme backgrounds
// warns: Cannot open
// warns: Error decoding
// warns: Unsupported image format
// warns: Cannot set file position
// warns: Rejecting image
// warns: allocation limit
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import qs.Ui
import "lib"
import "plugins/background"

// A picture the desktop (plugins/background) cannot read never holds it up:
// none there at all; the old one deleted under a change; the one shown
// deleted, when a frame is needed again; a file chosen that is no picture;
// one the link names at a login; an SVG that names a pipe; one past what Qt
// decodes; and a pipe no one writes.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property var background: loader.item
  readonly property var desktop: background ? background.desktops.instances[0] || null : null
  // A frame was drawn; and the pipe's picture, read at last, was in one.
  property bool drew: false
  property bool syncedPipe: false
  property bool drewPipe: false

  // As in the shell: the desktop alone, still, would stop every timer.
  AnimationClock { }

  Waiter {
    id: waiter
    seconds: 6
  }

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }
  function path(name) { return home + "/" + name + ".ppm" }
  function shows(name) {
    const d = desktop
    return !!d && String(d.shown).includes("/" + name + ".ppm") && d.visible && !d.needed && !d.updatesEnabled
  }

  LazyLoader {
    id: loader
    Background {}
  }

  Connections {
    target: test.desktop ? test.desktop.contentItem.Window.window : null
    function onAfterAnimating() {
      const under = test.desktop.under
      test.syncedPipe = under.status === Image.Ready && String(under.source).includes("/d.ppm")
    }
    function onFrameSwapped() {
      test.drew = true
      if (test.syncedPipe) test.drewPipe = true
    }
  }

  // sh -c <script>, then <then>, with what it says.
  Process {
    id: shell
    property var then: null
    stdout: StdioCollector {
      id: said
      waitForEnd: true
    }
    function run(script, then) {
      shell.then = then
      command = ["sh", "-c", script]
      running = true
    }
    onExited: then(said.text)
    Component.onCompleted: run("for p in a:120 b:377 c:200; do { printf 'P6\\n64 40\\n255\\n'; head -c 7680 /dev/zero | tr '\\000' \"\\\\${p#*:}\"; } >\"$HOME/${p%:*}.ppm\"; done; echo words >\"$HOME/junk.ppm\"; mkfifo \"$HOME/d.ppm\"; mkdir -p \"$HOME/.local/state/nova/current\"", () => {
      loader.active = true
      waiter.when(() => test.drew && test.desktop.visible, "a desktop with no picture shown", test.none)
    })
  }

  // The screen's last pixel.
  function none() {
    shell.run("grim -t ppm - | tail -c 3 | od -An -tx1 | tr -d ' \\n'", pixel => {
      check("#" + pixel === String(Commons.Color.background), "with no picture to be had, the desktop has the theme's colour: " + pixel)
      shell.run("ln -s \"$HOME/a.ppm\" \"$HOME/.local/state/nova/current/background\"", () => {
        background.bring(path("a"), {})
        waiter.when(() => shows("a"), "the first picture shown", oldGone)
      })
    })
  }

  function oldGone() {
    shell.run("rm \"$HOME/a.ppm\"", () => {
      background.bring(path("b"), {})
      waiter.when(() => shows("b"), "with the old picture gone, the new one still comes", () => {
        check(true, "with the old picture gone, the new one still comes")
        junk()
      })
    })
  }

  function junk() {
    background.bring(path("junk"), {})
    waiter.when(() => shows("b") && background.file === "", "a file that is no picture leaves the one shown", () => {
      check(true, "a file that is no picture leaves the one shown")
      shownGone()
    })
  }

  // The window, mapped again as its screen moves, needs a frame.
  property int moves: 0
  property bool hidden: false
  Connections {
    target: test.desktop
    function onVisibleChanged() { if (!test.desktop.visible) test.hidden = true }
  }
  function remap(then) {
    hidden = false
    shell.run("swaymsg output HEADLESS-1 position " + 100 * ++moves + " 0", () =>
      waiter.when(() => hidden, "the desktop mapped again", then))
  }

  function shownGone() {
    shell.run("rm \"$HOME/b.ppm\" && ln -sfn \"$HOME/c.ppm\" \"$HOME/.local/state/nova/current/background\"", () => remap(() =>
      waiter.when(() => shows("c"), "with the picture shown gone, the one the link names comes", () => {
        check(true, "with the picture shown gone, the one the link names comes")
        login()
      })))
  }

  // The link still names a picture that cannot be read, which nova-theme
  // offers too.
  function login() {
    shell.run("for n in e f; do echo words >\"$HOME/$n.ppm\"; done; cp \"$HOME/c.ppm\" \"$HOME/g.ppm\"; printf '%s\\n' \"$HOME/e.ppm\" \"$HOME/f.ppm\" \"$HOME/g.ppm\" >\"$HOME/bg-list\"; ln -sfn \"$HOME/e.ppm\" \"$HOME/.local/state/nova/current/background\"", () => {
      background.bring(path("e"), { quiet: true })
      waiter.when(() => shows("g"), "a login with a picture that cannot be read shows the first that can", () => {
        check(true, "a login with a picture that cannot be read shows the first that can")
        linked()
      })
    })
  }

  // Qt, opening the pipe, would read no other picture after it.
  function linked() {
    shell.run("mkfifo \"$HOME/pipe.png\"; printf '<svg xmlns=\"http://www.w3.org/2000/svg\" xmlns:xlink=\"http://www.w3.org/1999/xlink\" width=\"64\" height=\"40\"><rect width=\"64\" height=\"40\" fill=\"teal\"/><image width=\"9\" height=\"9\" xlink:href=\"%s\"/></svg>' \"$HOME/pipe.png\" >\"$HOME/linked.svg\"; vips black \"$HOME/vast.png\" 9000 9000 --bands 3", () => {
      const showing = name => String(desktop.shown).includes(name) && !desktop.fading && !desktop.needed && !desktop.updatesEnabled
      background.bring(home + "/linked.svg", {})
      waiter.when(() => showing("/linked.svg"), "an SVG that names a pipe shows, drawn without it", () => {
        check(true, "an SVG that names a pipe shows, drawn without it")
        background.bring(home + "/vast.png", {})
        waiter.when(() => showing("/vast.png"), "a picture of 81 megapixels, past what Qt decodes, shows", () => {
          check(true, "a picture of 81 megapixels, past what Qt decodes, shows")
          pipe()
        })
      })
    })
  }

  function pipe() {
    background.bring(path("d"), { quiet: true })
    remap(() => waiter.when(() => desktop.visible, "a picture never read still has the desktop shown", () => {
      check(desktop.under.status === Image.Loading, "a picture never read still has the desktop shown")
      shell.run("{ printf 'P6\\n64 40\\n255\\n'; head -c 7680 /dev/zero; } >\"$HOME/d.ppm\"", () =>
        waiter.when(() => test.drewPipe, "and once it is read, it is drawn", () => {
          check(true, "and once it is read, it is drawn")
          console.log("DONE")
          Qt.quit()
        }))
    }))
  }
}
