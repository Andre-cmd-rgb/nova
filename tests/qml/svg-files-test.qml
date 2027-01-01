// quickshell: untrusted-files.patch
// warns: QSvgHandler: Image "/
// warns: QSvgHandler: Style sheet file not loaded
// warns: Could not create image from "data:
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"

// An SVG drawn as a picture reads no file it names: an <image> is drawn
// only from a data: URL, and a style sheet only from the document itself
// (packaging/qt6-svg/untrusted-files.patch). Qt SVG 6.12 read either: a
// picture that named a FIFO, or a pipe of the shell's own as
// /proc/self/fd/N (no file of its own needed, and Flatpak's validator
// passes such an icon), kept the thread drawing it waiting for as long as
// the pipe's writer lived. Through Quickshell's icon provider, as the tray,
// the menu and the App Center draw an app's icon, that is the shell's main
// thread, the lock screen's too. Checked, with the SVGs in the test's home
// and a child of the shell's that never writes to its pipe:
//
//   - an <image> naming a picture file beside the SVG is not drawn (with
//     Arch's Qt SVG, it is: the test then says what it needs and is
//     skipped, or fails under NOVA_STRICT_TESTS, before anything waits);
//   - an <image> of a data: URL is drawn, as a file and as an icon; one
//     of a data: URL that holds no picture, or cannot be decoded, is left
//     out with Qt's own warning for it (not one that says a file was not
//     read: the warns lines above take a file's alone);
//   - an <image> naming /proc/self/fd/N of that pipe, and a style sheet
//     naming it, are drawn at once without it, as a file (Qt's image
//     thread) and as an icon (the main thread).
//
// A hang ends the run before DONE, which fails it.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function finish() {
    holder.running = false
    console.log("DONE")
    Qt.quit()
  }

  Waiter {
    id: waiter
    seconds: 10
  }

  // A picture of 16 by 16 pixels: a square of <fill>, and over it <inside>.
  function svg(fill, inside, before) {
    return (before ?? "") + '<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink"'
      + ' width="16" height="16" viewBox="0 0 16 16"><rect width="16" height="16" fill="' + fill + '"/>'
      + (inside ?? "") + '</svg>\n'
  }
  function image(href) {
    return '<image width="16" height="16" preserveAspectRatio="none" xlink:href="' + href + '"/>'
  }
  // Red, 4 by 4 pixels, as a PNG.
  readonly property string redPng: "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAIAAAAmkwkpAAAAEElEQVR42mP4z8AARwzEcQCukw/xOF6MEQAAAABJRU5ErkJggg=="

  // Writes <files>, [name, text] pairs, into the home, then goes on.
  Process {
    id: writer
    onExited: code => {
      test.check(code === 0, "the pictures are written")
      if (code === 0) test.next()
      else test.finish()
    }
  }
  function write(files) {
    writer.exec(["sh", "-c", 'cd "$HOME" && while [ $# -gt 0 ]; do printf "%s" "$2" >"$1" && shift 2 || exit 1; done', "sh"]
      .concat(...files))
  }

  // A child whose output the shell reads through a pipe it never writes to.
  Process {
    id: holder
    command: ["sleep", "100"]
    stdout: SplitParser {}
  }

  // The shell's own descriptor of that pipe, as /proc/self/fd/<it> names it.
  property string pipe: ""
  Process {
    id: finder
    stdout: StdioCollector { id: found }
    onExited: test.pipe = found.text.trim()
  }

  FloatingWindow {
    implicitWidth: 136
    implicitHeight: 20
    color: "black"

    Item {
      id: cells
      width: 128
      height: 16

      Image { id: probeFile; x: 0; width: 16; height: 16; asynchronous: true; cache: false }
      Image { id: dataFile; x: 16; width: 16; height: 16; asynchronous: true; cache: false }
      Image { id: dataIcon; x: 32; width: 16; height: 16; sourceSize: Qt.size(16, 16); cache: false }
      Image { id: pipeFile; x: 48; width: 16; height: 16; asynchronous: true; cache: false }
      Image { id: pipeIcon; x: 64; width: 16; height: 16; sourceSize: Qt.size(16, 16); cache: false }
      Image { id: sheetFile; x: 80; width: 16; height: 16; asynchronous: true; cache: false }
      Image { id: sheetIcon; x: 96; width: 16; height: 16; sourceSize: Qt.size(16, 16); cache: false }
      Image { id: badDataFile; x: 112; width: 16; height: 16; asynchronous: true; cache: false }
    }
  }

  FileView {
    id: grabbed
    blockLoading: true
    printErrors: false
  }

  // The colour drawn at the middle of each cell, as [r, g, b].
  property var colours: null
  function grab() {
    colours = null
    cells.grabToImage(result => {
      const path = test.home + "/cells.ppm"
      if (!result.saveToFile(path)) {
        test.colours = []
        return
      }
      grabbed.path = ""
      grabbed.path = path
      const bytes = new Uint8Array(grabbed.data())
      let at = 0
      const field = () => {
        while (bytes[at] === 10 || bytes[at] === 32) at++
        let word = ""
        while (bytes[at] !== 10 && bytes[at] !== 32) word += String.fromCharCode(bytes[at++])
        return word
      }
      field()
      const width = Number(field()), height = Number(field())
      field()
      at++
      const colours = []
      for (let cell = 0; cell < 8; cell++) {
        const x = Math.floor((cell * 16 + 8) * width / cells.width), y = Math.floor(8 * height / cells.height)
        const i = at + (y * width + x) * 3
        colours.push([bytes[i], bytes[i + 1], bytes[i + 2]])
      }
      test.colours = colours
    })
  }

  function looks(colour, want) {
    return colour !== undefined && colour.every((v, i) => Math.abs(v - want[i]) < 40)
  }
  function shows(cell, want, what) {
    check(looks(colours[cell], want), what + ": " + JSON.stringify(colours[cell]))
  }

  function fileUrl(name) {
    return "file://" + home + "/" + name
  }
  function iconUrl(name) {
    return Quickshell.iconPath(home + "/" + name)
  }

  // ---------------------------------------------------------------- steps

  property int step: 0
  readonly property var steps: [
    () => write([
      ["red.ppm", "P3\n1 1\n255\n255 0 0\n"],
      ["probe.svg", svg("#0000ff", image(home + "/red.ppm"))],
      ["data.svg", svg("#0000ff", image(redPng))],
      ["baddata.svg", svg("#0000ff", image("data:image/png;base64,bm90IGEgcGljdHVyZQ==") + image("data:image/png;base64"))],
    ]),
    () => {
      probeFile.source = fileUrl("probe.svg")
      waiter.when(() => probeFile.status === Image.Ready, "an SVG naming a picture file loads", next)
    },
    () => {
      grab()
      waiter.when(() => colours !== null, "the probe is drawn", next)
    },
    () => {
      // Arch's Qt SVG draws the file: what follows would wait for good.
      if (looks(colours[0], [255, 0, 0])) {
        console.log("NEEDS Nova's Qt SVG, packaging/qt6-svg: this Qt SVG draws an <image> from a file")
        Qt.quit()
        return
      }
      shows(0, [0, 0, 255], "an SVG's <image> naming a picture file is not drawn")
      dataFile.source = fileUrl("data.svg")
      dataIcon.source = iconUrl("data.svg")
      badDataFile.source = fileUrl("baddata.svg")
      waiter.when(() => dataFile.status === Image.Ready && dataIcon.status === Image.Ready && badDataFile.status === Image.Ready,
        "SVGs with a data: image load", next)
    },
    () => {
      holder.running = true
      waiter.when(() => holder.processId > 0, "the child that holds the pipe starts", next)
    },
    () => {
      finder.exec(["sh", "-c", 'p=$(readlink "/proc/$1/fd/1") && for f in /proc/$2/fd/*; do [ "$(readlink "$f")" = "$p" ] && echo "${f##*/}" && exit 0; done; exit 1',
        "sh", String(holder.processId), String(Quickshell.processId)])
      waiter.when(() => /^[0-9]+$/.test(pipe), "the shell's end of the pipe is found", next)
    },
    () => write([
      ["pipe.svg", svg("#0000ff", image("/proc/self/fd/" + pipe))],
      ["sheet.svg", svg("#00ff00", "", '<?xml version="1.0"?>\n<?xml-stylesheet type="text/css" href="/proc/self/fd/' + pipe + '"?>\n')],
    ]),
    () => {
      pipeFile.source = fileUrl("pipe.svg")
      waiter.when(() => pipeFile.status === Image.Ready, "an SVG naming the pipe in an <image> loads on Qt's image thread, without waiting", next)
    },
    () => {
      // Drawn on this thread: a wait here is the shell's main thread's.
      pipeIcon.source = iconUrl("pipe.svg")
      check(pipeIcon.status === Image.Ready, "an SVG naming the pipe in an <image> loads as an icon, on the main thread, without waiting")
      sheetFile.source = fileUrl("sheet.svg")
      waiter.when(() => sheetFile.status === Image.Ready, "an SVG naming the pipe as its style sheet loads on Qt's image thread, without waiting", next)
    },
    () => {
      sheetIcon.source = iconUrl("sheet.svg")
      check(sheetIcon.status === Image.Ready, "an SVG naming the pipe as its style sheet loads as an icon, on the main thread, without waiting")
      grab()
      waiter.when(() => colours !== null, "the pictures are drawn", next)
    },
    () => {
      shows(1, [255, 0, 0], "an SVG's <image> of a data: URL is drawn")
      shows(2, [255, 0, 0], "and so as an icon")
      shows(3, [0, 0, 255], "an SVG whose <image> names the pipe is drawn without it")
      shows(4, [0, 0, 255], "and so as an icon")
      shows(5, [0, 255, 0], "an SVG whose style sheet names the pipe is drawn without it")
      shows(6, [0, 255, 0], "and so as an icon")
      shows(7, [0, 0, 255], "an SVG whose <image> is a data: URL of no picture is drawn without it")
      finish()
    },
  ]

  function next() {
    steps[step++]()
  }

  Component.onCompleted: next()
}
