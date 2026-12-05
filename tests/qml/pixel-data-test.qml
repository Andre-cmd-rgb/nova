// quickshell: pixel-data-sizes.patch
// bus: session
// stub: bin/dbus-app dbus-app
// warns: Dropped a notification picture
// warns once: tray icon pictures
// warns once: Unable to create pixmap for tray icon
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Notifications
import Quickshell.Services.SystemTray
import "lib"

// Pictures an app sends as raw pixels, a tray icon's IconPixmap and a
// notification's image-data hint, are read only as far as they hold. Any
// app can send one that says it is larger than it is, and Quickshell 0.3.2
// read past its end: a tray icon of 65535 by 65535 pixels in 4 bytes
// crashed the shell, at every start while the app stayed, and so did a
// notification's picture of 4000 by 4000 in 16 bytes; at 65535 by 65535 it
// crashed or hung. A hint of another D-Bus type aborted it. Nova's
// Quickshell drops such a picture (packaging/quickshell/pixel-data-sizes.patch).
// Checked, on a bus of the test's own, with a stand-in app (stubs/dbus-app)
// and gdbus:
//
//   - a tray icon whose only picture is short draws Quickshell's stand-in
//     for none, and the shell goes on; one with a name shows the name;
//   - a tray icon's good picture shows, in its colour, beside a short one
//     Quickshell 0.3.2 would have picked for being the larger;
//   - of a tray icon's list, the first 64 pictures are read and the first
//     16 good ones kept: a better one after them is not drawn;
//   - a tray icon's picture over 1024 pixels a side is dropped, whole as it
//     may be; without that cap, one of 2147483647 by 2147483647 in 4 bytes
//     would abort the shell, its width x height x 4 overflowing to a
//     negative size, which 4 bytes pass;
//   - the pictures a tray icon's list keeps hold 4 MiB at most, as one of
//     1024 by 1024 does: a green one of 16 by 16 after such a red one, and
//     a green one sent with 5 MiB before a red one of a pixel, are dropped,
//     and the red drawn (an icon has four lists, and kept 64 MiB a list);
//   - the tray's dropped pictures are one warning, however many there are
//     (200 in one list), not one each (// warns once, above);
//   - a notification's picture that is short, over 4096 pixels a side,
//     narrower in its rows than its width, of other channels than its
//     alpha says, of 16 bits a sample, or of another D-Bus type
//     (image-data, image_data or icon_data) is no picture;
//   - a notification's good picture shows each row in its colour, read at
//     the rowstride its sender gives: four channels with 4 bytes past each
//     row, three with none, and three with each row padded to 4 bytes but
//     the last, as libnotify sends a GdkPixbuf's;
//   - a notification replaced again and again, by a taller picture and back,
//     while Qt loads the picture on its own thread: the shell goes on, and
//     the last picture shows, of 2048 by 2048 pixels kept at 256 by 256
//     (tests/qml/notifications-memory-test.qml has the cap).
//
// A crash, or a hang, ends the run before DONE, which fails it.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    check(ok, what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  property bool finished: false
  function finish() {
    finished = true
    console.log("DONE")
    Qt.quit()
  }

  // The app's start and a notification's way through gdbus take a moment
  // more on a busy machine than the default 3 s.
  Waiter {
    id: waiter
    seconds: 10
  }

  // <count> bytes of <pixel> over and over.
  function fill(count, pixel) {
    const bytes = []
    for (let i = 0; i < count; i++) bytes.push(pixel[i % pixel.length])
    return bytes
  }

  // A picture's bytes: each row its pixels, then zeros up to <stride>, but
  // the last, which ends with its pixels, as libnotify sends it.
  function rows(stride, ...pixelRows) {
    let bytes = []
    pixelRows.forEach((pixels, y) => {
      const row = [].concat(...pixels)
      bytes = bytes.concat(row, y === pixelRows.length - 1 ? [] : fill(stride - row.length, [0]))
    })
    return bytes
  }

  // ----- the notifications -----

  // What the server got, by summary; and the one an app replaces.
  property var notes: ({})
  property var replacedNote: null

  NotificationServer {
    imageSupported: true
    onNotification: note => {
      note.tracked = true
      test.notes[note.summary] = note
      if (note.summary === "replaced") test.replacedNote = note
    }
  }

  // An image-data hint: width, height, bytes a row, alpha, channels and the
  // bytes, at 8 bits a sample or <bits>.
  function picture(w, h, stride, alpha, channels, bytes, bits = 8) {
    return "{'image-data': <(int32 " + w + ", int32 " + h + ", int32 " + stride + ", " + alpha
      + ", int32 " + bits + ", int32 " + channels + ", [byte " + bytes.join(", ") + "])>}"
  }

  readonly property var red: [255, 0, 0, 255]
  readonly property var yellow: [255, 255, 0, 255]
  readonly property var green: [0, 255, 0]
  readonly property var blue: [0, 0, 255]
  readonly property var white: [255, 255, 255]
  readonly property var cyan: [0, 255, 255]

  // Each notification: its summary, and its hints.
  readonly property var sent: [
    ["short", picture(4000, 4000, 16000, true, 4, fill(16, [7]))],
    ["huge", picture(65535, 65535, 262140, true, 4, fill(4, [7]))],
    ["wide", picture(4097, 1, 16388, true, 4, fill(16388, [7]))],
    ["narrow rows", picture(4, 4, 8, true, 4, fill(64, [7]))],
    ["channels", picture(4, 4, 16, true, 3, fill(64, [7]))],
    // As many bytes as it says at 16 bits a sample, which Quickshell would
    // read as 8.
    ["bits", picture(4, 4, 32, true, 4, fill(128, [7]), 16)],
    ["type struct", "{'image-data': <(int32 4,)>}"],
    ["type array", "{'image-data': <[int32 4, 4]>}"],
    ["type map", "{'image_data': <@a{sv} {}>}"],
    ["type icon_data", "{'icon_data': <(int32 4, int32 4, int32 16)>}"],
    // 4 bytes past each row: Quickshell 0.3.2 read the second row 4 bytes
    // early, its first pixel from the first row's padding.
    ["rgba rows", picture(4, 2, 20, true, 4, rows(20, fill(4, [red]), fill(4, [yellow])))],
    // No padding: 0.3.2 read the second row 3 bytes late (and past the end).
    ["rgb rows", picture(3, 2, 9, false, 3, rows(9, fill(3, [green]), [blue, white, blue]))],
    // libnotify's GdkPixbuf: rows padded to 4 bytes, the last not.
    ["gdk rows", picture(3, 2, 12, false, 3, rows(12, fill(3, [green]), fill(3, [cyan])))],
  ]
  readonly property var dropped: ["short", "huge", "wide", "narrow rows", "channels", "bits",
    "type struct", "type array", "type map", "type icon_data"]

  function notify(note) {
    const [summary, hints] = note
    return ["gdbus", "call", "--session", "--dest", "org.freedesktop.Notifications",
      "--object-path", "/org/freedesktop/Notifications", "--method", "org.freedesktop.Notifications.Notify",
      "Test", "0", "", summary, "", "[]", hints, "0"]
  }

  property int sending: 0
  Process {
    id: send
    stderr: StdioCollector { id: sendErrors }
    onExited: code => {
      if (code !== 0) {
        test.check(false, "gdbus sends " + test.sent[test.sending][0] + " (" + sendErrors.text.trim() + ")")
        test.finish()
      } else if (++test.sending < test.sent.length) {
        send.exec(test.notify(test.sent[test.sending]))
      }
    }
  }

  // The app again: a notification of 2048 by 2048 pixels, replaced by one
  // of 1 by 4096 and back, 30 times, as fast as the server answers.
  property bool replacing: false
  property bool replaced: false
  Process {
    id: replacer
    command: ["dbus-app", "replace", "30", "2048x2048:8192:4:4080c0ff", "1x4096:4:4:070707ff"]
    stderr: StdioCollector { id: replacerErrors }
    onExited: code => {
      if (code !== 0) {
        test.check(false, "the app replaces its notification (" + replacerErrors.text.trim() + ")")
        test.finish()
      }
      test.replaced = true
    }
  }

  // ----- the tray -----

  // The app, its icons: one with a good picture of 8 pixels in blue and a
  // short one larger; one with a short picture alone; one with a short
  // picture and a name; one with a good picture of a pixel in red, 63 of no
  // size and a better one in green after them, and one with 16 of 2 pixels
  // in red and the green one after them (neither shows the green); one with
  // the red pixel and a green picture of 1025 by 1, and one with the red
  // pixel and a picture of 2147483647 by 2147483647 in 4 bytes (neither
  // shows the larger, which Quickshell would pick); one with a whole red
  // picture of 1024 by 1024 and the green one, and one with the green one
  // sent with 5 MiB and the red pixel (neither shows the green, past the
  // list's 4 MiB); and one with a name and 200 pictures of no size.
  readonly property string redPixel: "1x1:4:ffff0000"
  readonly property string greenSquare: "16x16:1024:ff00ff00"
  Process {
    id: app
    running: true
    command: ["dbus-app", "tray", "pair", "", "8x8:256:ff0000ff", "1024x1024:16",
      "--", "short", "", "65535x65535:4",
      "--", "named", "nova-calculator", "65535x65535:4",
      "--", "many", "", test.redPixel].concat(Array(63).fill("0x0:0"), [test.greenSquare,
      "--", "kept", ""], Array(16).fill("2x2:16:ffff0000"), [test.greenSquare,
      "--", "wide", "", test.redPixel, "1025x1:4100:ff00ff00",
      "--", "giant", "", test.redPixel, "2147483647x2147483647:4",
      "--", "budget", "", "1024x1024:4194304:ffff0000", test.greenSquare,
      "--", "padded", "", "16x16:5242880:ff00ff00", test.redPixel,
      "--", "flood", "nova-calculator"], Array(200).fill("0x0:0"))
    stderr: StdioCollector { id: appErrors }
    onExited: {
      if (test.finished) return
      test.check(false, "the app stays (" + appErrors.text.trim() + ")")
      test.finish()
    }
  }

  function trayItem(id) {
    return SystemTray.items.values.find(item => item.id === id) ?? null
  }

  // ----- where the pictures show -----

  FloatingWindow {
    implicitWidth: 184
    implicitHeight: 40
    color: "black"

    Item {
      id: cells
      width: 176
      height: 16

      Image { id: pairIcon; x: 0; width: 16; height: 16; sourceSize: Qt.size(16, 16) }
      Image { id: shortIcon; x: 16; width: 16; height: 16; sourceSize: Qt.size(16, 16) }
      Image { id: manyIcon; x: 32; width: 16; height: 16; sourceSize: Qt.size(16, 16) }
      Image { id: keptIcon; x: 48; width: 16; height: 16; sourceSize: Qt.size(16, 16) }
      // Each pixel of a notification's picture as a block, for its rows.
      Image { id: rgbaPicture; x: 64; width: 16; height: 16; smooth: false }
      Image { id: rgbPicture; x: 80; width: 16; height: 16; smooth: false }
      Image { id: gdkPicture; x: 96; width: 16; height: 16; smooth: false }
      Image { id: wideIcon; x: 112; width: 16; height: 16; sourceSize: Qt.size(16, 16) }
      Image { id: giantIcon; x: 128; width: 16; height: 16; sourceSize: Qt.size(16, 16) }
      Image { id: budgetIcon; x: 144; width: 16; height: 16; sourceSize: Qt.size(16, 16) }
      Image { id: paddedIcon; x: 160; width: 16; height: 16; sourceSize: Qt.size(16, 16) }
    }

    // Loaded on Qt's image thread, as any Image that loads in the
    // background asks for it, so that the patch's lock is what is tested:
    // Nova's own load such a picture on the main thread (Util.loadsAsync).
    Image {
      id: replacedPicture
      y: 20
      width: 16
      height: 16
      asynchronous: true
      cache: false
      source: test.replacedNote ? test.replacedNote.image : ""
    }
  }

  FileView {
    id: grabbed
    blockLoading: true
    printErrors: false
  }

  // The colour drawn at each point, as [r, g, b]: the tray icons' at their
  // middle, but for the stand-in, whose top right quarter is purple (and
  // its top left black); the notifications' at the first pixel of each row.
  readonly property var points: [[8, 8], [28, 4], [40, 8], [56, 8], [66, 4], [66, 12], [82, 4], [82, 12], [98, 4], [98, 12], [120, 8], [136, 8], [152, 8], [168, 8]]
  property var colours: null
  function grab() {
    cells.grabToImage(result => {
      const path = test.home + "/cells.ppm"
      if (!result.saveToFile(path)) {
        test.colours = []
        return
      }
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
      for (const [px, py] of test.points) {
        const x = Math.floor(px * width / cells.width), y = Math.floor(py * height / cells.height)
        const i = at + (y * width + x) * 3
        colours.push([bytes[i], bytes[i + 1], bytes[i + 2]])
      }
      test.colours = colours
    })
  }

  function looks(colour, want) {
    return colour !== undefined && colour.every((v, i) => Math.abs(v - want[i]) < 40)
  }

  function shows(at, want, what) {
    check(looks(colours[at], want), what + ": " + JSON.stringify(colours[at]))
  }

  // ---------------------------------------------------------------- steps

  property int step: 0
  readonly property var steps: [
    () => waiter.when(() => ["pair", "short", "named", "many", "kept", "wide", "giant", "budget", "padded", "flood"].every(id => trayItem(id)?.icon), "the app's ten tray icons are there", next),
    () => {
      same(trayItem("named").icon.startsWith("image://icon/nova-calculator"), true, "a tray icon with a name and a short picture shows the name")
      // One at a time, so that a crash says which.
      pairIcon.source = trayItem("pair").icon
      loads([pairIcon], "a tray icon with a good picture and a short one loads")
    },
    () => {
      shortIcon.source = trayItem("short").icon
      loads([shortIcon], "a tray icon with a short picture alone loads")
    },
    () => {
      manyIcon.source = trayItem("many").icon
      keptIcon.source = trayItem("kept").icon
      loads([manyIcon, keptIcon], "tray icons of many pictures load")
    },
    () => {
      wideIcon.source = trayItem("wide").icon
      loads([wideIcon], "a tray icon with a picture over 1024 pixels a side loads")
    },
    () => {
      giantIcon.source = trayItem("giant").icon
      loads([giantIcon], "a tray icon with a picture of 2147483647 by 2147483647 in 4 bytes loads")
    },
    () => {
      budgetIcon.source = trayItem("budget").icon
      paddedIcon.source = trayItem("padded").icon
      loads([budgetIcon, paddedIcon], "tray icons whose lists hold more than 4 MiB load")
    },
    () => {
      send.exec(notify(sent[0]))
      waiter.when(() => sent.every(([summary]) => notes[summary]), "the server has every notification", next)
    },
    () => {
      for (const summary of dropped)
        same(notes[summary].image, "", "a notification's picture that does not hold what it says is none: " + summary)
      for (const summary of ["rgba rows", "rgb rows", "gdk rows"])
        check(notes[summary].image !== "", "a notification's good picture is one: " + summary)
      rgbaPicture.source = notes["rgba rows"].image
      rgbPicture.source = notes["rgb rows"].image
      gdkPicture.source = notes["gdk rows"].image
      waiter.when(() => [rgbaPicture, rgbPicture, gdkPicture].every(image => image.status === Image.Ready), "the notifications' good pictures load", next)
    },
    () => {
      grab()
      waiter.when(() => colours !== null, "the pictures are drawn", next)
    },
    () => {
      shows(0, [0, 0, 255], "a tray icon's good picture shows, in blue, beside a short one")
      shows(1, [217, 0, 216], "a tray icon with a short picture alone draws Quickshell's stand-in for none")
      shows(2, [255, 0, 0], "a tray icon's 65th picture, in green, is not read: its first, in red, shows")
      shows(3, [255, 0, 0], "a tray icon's 17th good picture is not kept: its first 16, in red, show")
      shows(4, [255, 0, 0], "a picture of four channels, 4 bytes past each row, shows its first row in red")
      shows(5, [255, 255, 0], "and its second in yellow, from where the sender put it")
      shows(6, [0, 255, 0], "a picture of three channels, no bytes past a row, shows its first row in green")
      shows(7, [0, 0, 255], "and its second in blue, from where the sender put it")
      shows(8, [0, 255, 0], "libnotify's picture of three channels, rows padded but the last, shows its first row in green")
      shows(9, [0, 255, 255], "and its second in cyan")
      shows(10, [255, 0, 0], "a tray icon's picture of 1025 by 1, in green, is dropped: its other, in red, shows")
      shows(11, [255, 0, 0], "a tray icon's picture of 2147483647 by 2147483647 in 4 bytes is dropped: its other, in red, shows")
      shows(12, [255, 0, 0], "a tray icon's green picture after a red one of 1024 by 1024 is past the list's 4 MiB: the red shows")
      shows(13, [255, 0, 0], "a tray icon's green picture sent with 5 MiB is past the list's 4 MiB: its other, in red, shows")
      replacer.running = true
      waiter.seconds = 40
      waiter.when(() => replaced, "the app replaces its notification 60 times", next)
    },
    () => {
      waiter.seconds = 10
      waiter.when(() => replacedPicture.status === Image.Ready && replacedPicture.implicitWidth === 256 && replacedPicture.implicitHeight === 256,
        "a notification's picture loaded on Qt's thread as the app replaced it: the shell goes on, and the last one shows", () => {
          check(true, "a notification's picture loaded on Qt's thread as the app replaced it: the shell goes on, and the last one shows")
          finish()
        })
    },
  ]

  function next() {
    steps[step++]()
  }

  // The next step once <images> have loaded, said as a check: a crash as
  // one loads ends the run with the one before it the last said.
  function loads(images, what) {
    waiter.when(() => images.every(image => image.status === Image.Ready), what, () => {
      check(true, what)
      next()
    })
  }

  Component.onCompleted: next()
}
