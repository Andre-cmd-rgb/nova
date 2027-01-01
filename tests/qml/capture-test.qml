// platform: wayland
// scale: 1.6
// warns: $HYPRLAND_INSTANCE_SIGNATURE is unset. Cannot connect to hyprland.
// warns: The active compositor does not support hyprland_global_shortcuts_v1.
// warns: GlobalShortcut will not work.
// warns: Failed to find render device
// warns: Render format initialization failed
// warns: /0.ppm
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "lib"
import "plugins/capture"
import "plugins/capture/Pick.js" as Pick

// A screenshot from the key to the file, by Nova's own commands, on a screen
// at a scale of 1.6: what is saved is pixel for pixel what was on the screen
// under what was picked, a window by a click, a region drawn, or one over two
// screens. And the rest of the picker: its keys, its purposes, the corner. The
// pointer and the keys are its functions, called as its windows call them.
// Pictures of each go to CI's.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property string shots: "/tmp/nova-shots/capture"

  readonly property string clients: JSON.stringify([
    client("left", 1, 20, 40, 370, 390, 2), client("right", 1, 410, 40, 370, 390, 1),
    client("floating", 1, 300, 150, 200, 120, 3, { floating: true }), client("elsewhere", 3, 0, 0, 800, 450, 0),
    client("behind", 1, 20, 40, 370, 390, 4, { hidden: true }),
    client("second", 2, 900, 100, 400, 300, 5), client("special", -98, 1000, 150, 200, 200, 6)])

  function client(title, workspace, x, y, w, h, used, more) {
    return Object.assign({ title: title, mapped: true, hidden: false, at: [x, y], size: [w, h], workspace: { id: workspace },
      floating: false, pinned: false, fullscreen: 0, focusHistoryID: used }, more)
  }

  function check(ok, what) {
    console.info((ok ? "ok   " : "FAIL ") + what)
  }

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    check(ok, what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  Waiter {
    id: waiter
    seconds: 10
    beatLooks: 20
  }

  // Runs a script, then <then> with what it printed.
  function run(script, then) {
    sh.command = ["sh", "-euc", script, "sh", test.home, test.shots]
    sh.then = then
    sh.running = true
  }
  Process {
    id: sh
    property var then: null
    stdout: StdioCollector { id: said }
    onExited: code => {
      if (code !== 0) test.check(false, "a script of the test's ends well: " + command[2])
      then(said.text.trim())
    }
  }

  // The screen as it is, among CI's pictures, a moment after for what fades in.
  function picture(name, then) {
    run("sleep 0.4; grim -o HEADLESS-1 \"$2/" + name + ".png\"", then)
  }

  // A desktop under it, with something small to see in it.
  PanelWindow {
    id: desk
    color: "#203040"
    anchors {
      top: true
      bottom: true
      left: true
      right: true
    }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Bottom
    Repeater {
      model: [[20, 40, 370, 390, "#1a1b26"], [410, 40, 370, 390, "#f4f4f0"], [300, 150, 200, 120, "#5a3050"]]
      Rectangle {
        required property var modelData
        x: modelData[0]
        y: modelData[1]
        width: modelData[2]
        height: modelData[3]
        color: modelData[4]
        clip: true
        Text {
          anchors.fill: parent
          anchors.margins: 12
          text: "The quick brown fox jumps over the lazy dog. ".repeat(30)
          textFormat: Text.PlainText
          wrapMode: Text.Wrap
          color: modelData[0] === 410 ? "#303030" : "#c0caf5"
          font.pixelSize: 11
        }
      }
    }
  }

  QtObject {
    id: screenLock
    property bool locked: false
  }

  Capture {
    id: capture
    shell: ({ serviceFor: id => id === "nova.lock" ? screenLock : null })
  }

  // ---- -------------------------------------------------------------------------

  // The parts of a region over two screens fill the picture, with no pixel
  // between them, whatever the two scales and wherever it is drawn.
  function twoScreens() {
    const wrong = []
    for (const [left, right] of [[1.25, 1.6], [1.6, 1.25], [1, 1.5], [2, 1.3333333]]) {
      const screens = [{ name: "a", x: 0, y: 0, w: 1600, h: 900, ratio: left, still: 0 }, { name: "b", x: 1600, y: 0, w: 1600, h: 900, ratio: right, still: 1 }]
      for (let i = 0; i < 40; i++) {
        const got = Pick.target({ x: 10 + i * 0.37, y: 20 + i * 0.13, w: 2500 + i * 0.71, h: 300 + i * 0.29 }, screens)
        const [one, other] = got.parts.map(([still, x, y, w, h, wider, higher, left, top]) => ({ x: left, y: top, w: Math.round(w * wider), h: Math.round(h * higher) }))
        if (one.x !== 0 || one.x + one.w !== other.x || other.x + other.w !== got.w || one.y !== 0 || other.y !== 0 || one.h !== got.h || other.h !== got.h)
          wrong.push([left, right, i])
      }
    }
    same(wrong, [], "a region over two screens has no seam, at any two scales")
    const two = [{ name: "a", x: 0, y: 0, w: 800, h: 600, ratio: 1, still: 0 }, { name: "b", x: 800, y: 0, w: 800, h: 600, ratio: 1, still: 1 }]
    const window = Pick.target({ x: 780, y: 50, w: 400, h: 300 }, two)
    same([window.screen, window.logical], ["b", "800,50 380x300"], "a window over two screens is recorded on the one most of it is on")
  }

  function begin() {
    twoScreens()
    // Nova's commands as they are installed; the shell's own answers, the
    // clipboard and the other commands write down what they are given.
    run(`bin=\${PATH%%:*}; real=\$(cd "${Quickshell.env("TEST_PLUGINS")}/../../../../lib/nova/bin" && pwd)
      mkdir -p "$bin" "$2"
      for own in nova-capture-screenshot nova-capture-cut nova-user-dir; do ln -sf "$real/$own" "$bin/"; done
      printf '#!/bin/sh\\ncat >"$HOME/clipboard"\\n' >"$bin/wl-copy"
      for said in nova-shell nova-capture-text nova-capture-screenrecording nova-notification-send nova-image-edit; do
        printf '#!/bin/sh\\nfor word; do echo "$word"; done >"$HOME/%s.part"; mv "$HOME/%s.part" "$HOME/%s"\\n' $said $said $said >"$bin/$said"
      done
      chmod +x "$bin"/nova-shell "$bin"/wl-copy "$bin"/nova-capture-text "$bin"/nova-capture-screenrecording "$bin"/nova-notification-send "$bin"/nova-image-edit`,
      () => waiter.when(() => desk.width > 1, "the desktop is up", () => picture("desktop", clickWindow)))
  }

  // The commands written, gone with the test.
  function finish() {
    run(`bin=\${PATH%%:*}; rm -f "$bin"/nova-* "$bin"/wl-copy "$bin"/gpu-screen-recorder "$bin"/tesseract`, () => {
      console.info("DONE")
      Qt.quit()
    })
  }

  // The picker up, for <words>, the windows of this desktop on offer.
  function pick(words, then) {
    capture.ask(words)
    waiter.when(() => capture.opened && capture.known && capture.screens.every(s => s.still >= 0 && capture.ratios[s.name] > 0),
      "the screens stand still for " + words, () => {
        if (capture.screens.length === 1) same(capture.ratios["HEADLESS-1"], 1.6, "the screen's own pixels are told from its still")
        capture.found(JSON.stringify(capture.screens.map((s, i) => ({
          name: s.name, activeWorkspace: { id: i + 1 }, specialWorkspace: { id: i ? -98 : 0 } }))), test.clients)
        then()
      })
  }

  // What was saved last, against the same part of what was on the screen.
  function saved(part, then) {
    waiter.when(() => read("nova-shell") !== "", "the shell is told of it", () => {
      const words = read("nova-shell").split("\n")
      same(words.slice(0, 3), ["-q", "nova.capture", "show"], "by its own name")
      run(`rm "$1/nova-shell"
        magick "$2/desktop.png" -crop ${part} +repage -depth 8 "$1/want.rgb"
        magick "${words[4]}" -depth 8 "$1/got.rgb"
        cmp "$1/clipboard" "${words[4]}" && magick identify -format '%wx%h ' "${words[4]}"
        cmp -s "$1/want.rgb" "$1/got.rgb" && echo same || echo other`, text => {
          same(text, part.split("+")[0] + " same", "pixel for pixel what was seen at " + part)
          then(words[3], words[4])
        })
    })
  }

  FileView {
    id: file
    printErrors: false
    blockAllReads: true
  }
  function read(name) {
    file.path = test.home + "/" + name
    file.reload()
    return file.loaded ? file.text() : ""
  }

  function clickWindow() {
    run(`mkdir -p "$XDG_RUNTIME_DIR/nova/still-1"; touch -d '1 hour ago' "$XDG_RUNTIME_DIR/nova/still-1"`, () => pick("screenshot", () => {
      capture.hover(30, 50)
      same(capture.highlight.name, "left", "the window under the pointer")
      capture.hover(310, 160)
      same(capture.highlight.name, "floating", "a floating one over it")
      capture.hover(5, 5)
      same(capture.highlight.name, "HEADLESS-1", "beside them, the screen")
      capture.hover(430, 60)
      picture("picking", () => {
        capture.press(430, 60)
        capture.drag(431, 61)
        capture.release()
        same(capture.opened, false, "a click takes the window")
        // 410,40 370x390 at 1.6.
        saved("592x624+656+64", (still, path) => run(`ls "$XDG_RUNTIME_DIR/nova"`, left => {
          same(left.includes("still-"), false, "no still is left, nor those of a shell that died")
          corner(still, path)
        }))
      })
    }))
  }

  function corner(still, path) {
    capture.show(still, path)
    waiter.when(() => capture.corner && capture.corner.up, "the corner shows it", () => picture("corner", () => {
      capture.corner.pointed = true
      picture("corner-pointed", () => {
        capture.markup()
        waiter.when(() => read("nova-image-edit") !== "", "marked up", () => {
          const at = path.lastIndexOf("/")
          same(read("nova-image-edit").trim().split("\n"), [still, "", path.slice(0, at), path.slice(at + 1)], "the copy no app sees, saved beside the file")
          same(capture.shot, null, "and it leaves the corner")
          capture.show(still, path.replace(".png", ".mp4"))
          same(capture.last.file, path, "after a recording, the key still marks up the last screenshot")
          capture.show(still, path)
          waiter.when(() => capture.corner && capture.corner.up, "back in the corner", drawRegion)
        })
      })
    }))
  }

  function drawRegion() {
    // With a shot in the corner, which must not be in the next.
    pick("screenshot", () => {
      same(capture.shot, null, "the corner is emptied first")
      capture.press(100.4, 60.3)
      capture.drag(333, 222)
      capture.carrying = true
      capture.drag(343, 232)
      capture.carrying = false
      capture.drag(363.2, 262.8)
      picture("region", () => {
        capture.release()
        // From 110.4,70.3 to 363.2,262.8, at 1.6.
        saved("404x308+177+112", edges)
      })
    })
  }

  // The pointer stops a pixel short of the far edges.
  function edges() {
    pick("screenshot", () => {
      capture.press(799.5, 449.5)
      capture.drag(0, 0)
      capture.release()
      saved("1280x720+0+0", keys)
    })
  }

  function press(code, modifiers) {
    capture.key({ key: code, modifiers: modifiers || 0 })
  }

  function keys() {
    pick("screenshot", () => {
      capture.hover(5, 5)
      const names = []
      for (let i = 0; i < 5; i++) {
        press(Qt.Key_Tab)
        names.push(capture.highlight.name)
      }
      same(names, ["left", "right", "floating", "left", "right"], "TAB goes round the windows in reading order, none that is hidden")
      press(Qt.Key_Left)
      same(capture.highlight.name, "floating", "LEFT to the nearest that way")
      press(Qt.Key_Escape)
      same(capture.opened, false, "ESC gives up")
      locks()
    })
  }

  // Nothing of it is there when the screen is unlocked again.
  function locks() {
    pick("screenshot", () => {
      screenLock.locked = true
      same(capture.opened, false, "the lock ends it")
      const before = capture.folder
      capture.ask("screenshot")
      same(capture.folder, before, "and behind the lock it is not started")
      screenLock.locked = false
      capture.ask("screenshot")
      screenLock.locked = true
      waiter.stays(() => !capture.opened, "nor is it there where the lock came before the stills", () => {
        screenLock.locked = false
        stuck()
      })
    })
  }

  // A screen that never gives its picture, as one that is off.
  function stuck() {
    run(`printf '#!/bin/sh\nexec sleep 60\n' >"\${PATH%%:*}/grim"; chmod +x "\${PATH%%:*}/grim"`, () => {
      capture.ask("screenshot")
      waiter.when(() => read("nova-notification-send").includes("The screen could not be read"), "said, and the key is not dead", () => {
        same([capture.opened, capture.freezing], [false, false], "with nothing left open")
        run(`rm "\${PATH%%:*}/grim" "$1/nova-notification-send"`, record)
      })
    })
  }

  function record() {
    pick("record sound", () => waiter.when(() => !capture.able, "no recorder is installed", () => {
      same([capture.purpose, capture.sound, capture.microphone], ["record", true, false], "asked to record, with the sound")
      press(Qt.Key_Return)
      same(capture.opened, true, "nothing is taken without one")
      picture("recorder-missing", () => {
        press(Qt.Key_Escape)
        run(`for tool in gpu-screen-recorder tesseract; do printf '#!/bin/sh\n' >"\${PATH%%:*}/$tool"; chmod +x "\${PATH%%:*}/$tool"; done`, recordWindow)
      })
    }))
  }

  function recordWindow() {
    pick("record sound", () => waiter.when(() => capture.able, "a recorder is installed", () => {
      capture.hover(30, 50)
      press(Qt.Key_M)
      picture("record", () => {
        press(Qt.Key_Return)
        waiter.when(() => read("nova-capture-screenrecording") !== "", "the recorder is asked", () => {
          same(read("nova-capture-screenrecording").trim().split("\n"),
            ["--start", "HEADLESS-1", "20,40 370x390", "--with-desktop-audio", "--with-microphone-audio"], "for the window, in logical pixels")
          text()
        })
      })
    }))
  }

  function text() {
    pick("text", () => waiter.when(() => capture.able, "a reader is installed", () => {
      press(Qt.Key_Return, Qt.ControlModifier)
      waiter.when(() => read("nova-capture-text") !== "", "the reader is asked", () => {
        same(read("nova-capture-text").trim().split("\n"), ["--take", capture.folder, "1280x720", "0", "0", "0", "1280", "720", "1", "1", "0", "0"], "for the whole screen")
        secondScreen()
      })
    }))
  }

  // A second screen, at a scale of 1, to the right of the first.
  function secondScreen() {
    run("swaymsg -q create_output", () => waiter.when(() => capture.screens.length === 2, "a second screen", () => {
      const made = capture.screens[1].name
      run("swaymsg -q output HEADLESS-1 position 0 0; swaymsg -q output " + made + " resolution 1024x768 position 800 0", () => waiter.when(
        () => capture.screens[0].x === 0 && capture.screens[1].w === 1024 && capture.screens[1].x === 800, "to the right", () => overTwo(made)))
    }))
  }

  function overTwo(made) {
    pick("screenshot", () => {
      capture.hover(920, 120)
      same(capture.highlight.name, "second", "a window on the other screen")
      capture.hover(1010, 200)
      same(capture.highlight.name, "special", "and one of a special workspace over it")
      capture.press(700, 100)
      capture.drag(900, 200)
      picture("two-screens", () => {
        capture.release()
        waiter.when(() => read("nova-shell") !== "", "a region over both is taken", () =>
          run(`magick identify -format '%wx%h' "$(sed -n 5p "$1/nova-shell")"`, size => {
            same(size, "320x160", "at the finer screen's scale")
            stays(made)
          }))
      })
    })
  }

  function stays(made) {
    capture.focusedName = made
    capture.show(test.shots + "/two-screens.png", test.home + "/some.png")
    waiter.when(() => capture.corner && capture.corner.up, "the corner comes on the screen in focus", () => {
      capture.focusedName = "HEADLESS-1"
      same(capture.corner.screen.name, made, "and stays there, as it is dragged to another")
      unplugged(made)
    })
  }

  // The second screen gone in the middle of a drag on it, and another come
  // while the stills are made.
  function unplugged(made) {
    pick("screenshot", () => {
      capture.press(900, 100)
      capture.drag(1000, 200)
      run("swaymsg -q output " + made + " unplug", () => waiter.when(() => capture.screens.length === 1, "a screen is unplugged", () => {
        same(capture.opened, false, "the frozen screens go with it")
        capture.ask("screenshot")
        capture.frozen = "before another came"
        waiter.when(() => capture.opened && capture.frozen === capture.layout, "one that comes as the stills are made has one too", () => {
          same(capture.from, null, "with nothing of the drag left")
          capture.cancel()
          finish()
        })
      }))
    })
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(begin)
}
