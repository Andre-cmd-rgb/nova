// platform: wayland
// warns: Cannot set file position
// warns: broken.ppm
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Qt.labs.folderlistmodel
import "plugins/lock"

// The lock screen's view, as the lock and the greeter put it up: on a black
// window over the whole screen. What it draws is read back pixel by pixel
// (the view grabbed, saved and sampled), at each step:
//
//   - its picture still loading, and no backdrop there: nothing at all, the
//     window's black. A frame of flat colour, or the card without its
//     picture, flashed between the boot's black and the lock: white, on a
//     light theme. Qt reads images one at a time, on one thread: an image
//     from a FIFO nobody has written yet holds it, and the picture waits
//     behind it for as long as the test likes (the FIFO, written at last,
//     fails to load, as Qt cannot seek in it: the warning it prints);
//   - a file written beside the picture while it loads (nova-theme writes
//     beside it), and once it shows: its folder is read again, and the
//     picture is still the picture, neither shown early nor dropped;
//   - the picture once it comes: the picture, with the card;
//   - the backdrop nova-theme makes: ready before the first frame, the
//     finished view in it;
//   - a picture that is not there: the theme's colour and the card, as
//     soon as its folder is listed, and not a word in the log (a home nova-theme has not set up
//     yet: the warnings of the lock's images, the backdrop and the picture
//     not there, failed the whole shell's smoke run);
//   - one there that cannot be read: the same, once it has failed;
//   - one that never comes: nothing for 1.5 s, then the same;
//   - a fade (the boot's lock, the greeter): nothing until the window has
//     shown a frame, black, then the picture coming in.
//
// Each step waits for what it checks: the picture listed (loading, it would
// show then), the view revealed and its fade in done (shown 1); a grab is
// of a frame drawn after. The 1.5 s is the behaviour: the view is checked
// unrevealed at each look until its wait is over, and the wait over 1.5 s
// after the view was made: no sooner, less Qt's 5% for a coarse timer; how
// much later is not asked, a loaded machine being late by any amount, and
// the wait fails it if it never ends.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property string fifo: home + "/picture.ppm"
  readonly property string halves: home + "/halves.ppm"
  readonly property string backdrop: home + "/backdrop.ppm"
  readonly property string broken: home + "/broken.ppm"

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  // A 64x40 PPM, dark grey (64) on the left half and white on the right,
  // written by sh to <path> (a FIFO blocks until it is read).
  function ppmCommand(path) {
    return ["sh", "-c", "{ printf 'P6\\n64 40\\n255\\n'; i=0; while [ $i -lt 40 ]; do head -c 96 /dev/zero | tr '\\0' '\\100'; head -c 96 /dev/zero | tr '\\0' '\\377'; i=$((i+1)); done; } > \"$1\"", "sh", path]
  }

  // Holds Qt's image thread on the FIFO while its source is set.
  Image {
    id: blocker
    asynchronous: true
    cache: false
    visible: false
  }

  PanelWindow {
    id: screen
    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Ignore
    color: "black"
    WlrLayershell.layer: WlrLayer.Overlay

    // Where each step's view goes.
    Item {
      id: stage
      anchors.fill: parent
    }
  }

  // The grab, saved as a PPM and read back: no image is loaded for it, as
  // Qt loads every image on one thread, which the FIFO holds while it waits.
  // A PPM has no alpha: what is not drawn reads as black, as the screen
  // shows it over the black window.
  FileView {
    id: grabbed
    blockLoading: true
    printErrors: false
  }

  property int grabs: 0

  // How the view looks, 32 cells by 20: how many are drawn (not black), the
  // left and right halves' mean brightness, and the spread between the
  // brightest drawn cell and the darkest.
  function measure(path) {
    grabbed.path = ""
    grabbed.path = path
    const bytes = new Uint8Array(grabbed.data())
    // The header: P6, width, height, 255, each after whitespace.
    let at = 0
    const field = () => {
      while (bytes[at] === 10 || bytes[at] === 32) at++
      let word = ""
      while (bytes[at] !== 10 && bytes[at] !== 32) word += String.fromCharCode(bytes[at++])
      return word
    }
    const magic = field(), width = Number(field()), height = Number(field())
    field()
    at++
    const cols = 32, rows = 20
    let drawn = 0, left = 0, right = 0, low = 255, high = 0
    for (let r = 0; r < rows; r++) {
      for (let c = 0; c < cols; c++) {
        const x = Math.floor((c + 0.5) * width / cols), y = Math.floor((r + 0.5) * height / rows)
        const i = at + (y * width + x) * 3
        const lum = 0.2126 * bytes[i] + 0.7152 * bytes[i + 1] + 0.0722 * bytes[i + 2]
        if (Math.max(bytes[i], bytes[i + 1], bytes[i + 2]) > 4) {
          drawn++
          low = Math.min(low, lum)
          high = Math.max(high, lum)
        }
        if (c < cols / 2) left += lum
        else right += lum
      }
    }
    const cells = cols * rows
    return { magic: magic, drawn: drawn, cells: cells, left: left / (cells / 2), right: right / (cells / 2), spread: high - low }
  }

  Component {
    id: viewComponent
    LockView { anchors.fill: parent; takesInput: false }
  }

  property var view: null
  property double madeAt: 0

  function show(props) {
    if (view) view.destroy()
    madeAt = Date.now()
    reads = 0
    flips = 0
    view = viewComponent.createObject(stage, props)
    if (view.listing) view.listing.statusChanged.connect(() => { if (view.listing.status === FolderListModel.Ready) reads++ })
    view.pictureThereChanged.connect(() => flips++)
    view.waitedChanged.connect(() => waitedAt = Date.now())
    revealedAt = 0
    fullAt = 0
    between = false
    const made = view
    made.revealedChanged.connect(() => { if (made === view && made.revealed && !revealedAt) revealedAt = Date.now() })
    made.shownChanged.connect(() => {
      if (made !== view) return
      if (made.shown > 0 && made.shown < 1) between = true
      if (made.shown === 1 && !fullAt) fullAt = Date.now()
    })
    return view
  }

  // The view's picture folder read, and the picture found or lost, since
  // the count was set.
  property int reads: 0
  property int flips: 0
  // When the view's wait for a picture was over.
  property double waitedAt: 0
  // How the view came in, followed as it did: when it was revealed, when it
  // was shown whole, and whether it was ever shown in part on the way.
  property double revealedAt: 0
  property double fullAt: 0
  property bool between: false

  // A file written beside the picture: its folder read again.
  function beside(name, what) {
    reads = 0
    flips = 0
    sh.run(["sh", "-c", "echo x >\"$1\"", "sh", home + "/" + name], () => until(() => reads >= 1, what))
  }

  // The view as drawn.
  function grab(then) {
    view.grabToImage(result => {
      const path = home + "/grabs/" + (grabs++) + ".ppm"
      if (!result.saveToFile(path)) {
        check(false, "the grab is saved")
        then({ drawn: -1, cells: 0, left: 0, right: 0, spread: 0 })
        return
      }
      then(measure(path))
    })
  }

  Process {
    id: sh
    property var after: null
    function run(command, then) {
      after = then
      exec(command)
    }
    onExited: if (after) { const then = after; after = null; then() }
  }

  // ---------------------------------------------------------------- steps

  property int step: 0
  readonly property var steps: [
    // Files: the FIFO, the picture, and a backdrop of the same halves; the
    // grabs in a folder of their own, not the picture's.
    () => sh.run(["mkdir", home + "/grabs"], next),
    () => sh.run(["mkfifo", fifo], next),
    () => sh.run(ppmCommand(halves), next),
    () => sh.run(ppmCommand(backdrop), next),
    () => sh.run(["sh", "-c", "printf 'P6\\n64 40\\n255\\nxx' > \"$1\"", "sh", broken], next),

    // A picture still loading, and no backdrop there: nothing drawn.
    () => {
      blocker.source = "file://" + fifo
      show({ backdrop: home + "/no-backdrop.ppm", picture: halves })
      check(!view.revealed, "a picture loading: the view is not shown")
      until(() => view.pictureThere, "a picture loading: found in its folder")
    },
    () => grab(seen => {
      check(seen.drawn === 0, "a picture loading: nothing drawn, only the window's black (" + seen.drawn + " of " + seen.cells + " cells)")
      next()
    }),
    () => beside("beside-loading", "a file written beside the picture loading: its folder read again"),
    () => {
      check(!view.revealed && view.pictureThere && flips === 0, "and the picture still loading, the view not shown")
      next()
    },
    // The picture comes: then the picture, blurred, with the card.
    () => {
      Quickshell.execDetached(ppmCommand(fifo))
      until(() => view.pictureShown, "the picture comes once the image thread is let go")
    },
    () => until(() => view.shown === 1, "the picture once it comes: faded in"),
    () => grab(seen => {
      check(seen.drawn === seen.cells, "the picture once it comes: drawn over all of it (" + seen.drawn + " of " + seen.cells + ")")
      check(seen.right - seen.left > 60, "the picture once it comes: its dark half and its light half (" + Math.round(seen.left) + ", " + Math.round(seen.right) + ")")
      next()
    }),
    () => beside("beside-shown", "a file written beside the picture shown: its folder read again"),
    () => grab(seen => {
      check(view.pictureShown && flips === 0 && seen.drawn === seen.cells && seen.right - seen.left > 60, "and the picture stays (" + seen.drawn + " cells, " + Math.round(seen.left) + ", " + Math.round(seen.right) + ")")
      next()
    }),

    // The backdrop: ready before any frame, and drawn at once.
    () => {
      show({ backdrop: backdrop, picture: home + "/never.ppm" })
      check(view.backdropShown && view.revealed && view.shown === 1, "the backdrop: ready and shown before the first frame")
      grab(seen => {
        check(seen.drawn === seen.cells && seen.right - seen.left > 60, "the backdrop: the finished view in the first frames (" + seen.drawn + " cells, " + Math.round(seen.left) + ", " + Math.round(seen.right) + ")")
        next()
      })
    },

    // A picture that is not there, nor a backdrop: the theme's colour and
    // the card, once its folder is listed, well before the wait; the log
    // says nothing of them (the runner fails on a warning this test does
    // not list).
    () => {
      show({ backdrop: home + "/no-backdrop.ppm", picture: home + "/missing.ppm" })
      until(() => view.revealed, "a picture that is not there: the view is shown")
    },
    () => {
      check(!view.waited && !view.backdropThere && !view.pictureThere, "a picture that is not there: shown without the wait")
      until(() => view.shown === 1, "a picture that is not there: faded in")
    },
    () => grab(seen => {
      check(seen.drawn === seen.cells && Math.abs(seen.right - seen.left) < 4, "a picture that is not there: the theme's colour all over, and the card (" + seen.drawn + " cells, " + Math.round(seen.left) + ", " + Math.round(seen.right) + ")")
      next()
    }),

    // One there that cannot be read: the same, once it has failed.
    () => {
      show({ picture: broken })
      until(() => view.revealed, "a picture that cannot be read: the view is shown")
    },
    () => until(() => view.shown === 1, "a picture that cannot be read: faded in"),
    () => grab(seen => {
      check(seen.drawn === seen.cells && Math.abs(seen.right - seen.left) < 4, "a picture that cannot be read: the theme's colour all over, and the card (" + seen.drawn + " cells, " + Math.round(seen.left) + ", " + Math.round(seen.right) + ")")
      next()
    }),

    // One that never comes: nothing for 1.5 s, then the theme's colour.
    () => sh.run(["sh", "-c", "rm -f \"$1\" && mkfifo \"$1\"", "sh", fifo], next),
    () => {
      blocker.source = ""
      blocker.source = "file://" + fifo + "?again"
      show({ picture: halves })
      grab(seen => {
        check(seen.drawn === 0 && !view.waited, "a picture that does not come: nothing at first")
        early = false
        until(() => {
          if (!view.waited && (view.revealed || view.shown > 0)) early = true
          return view.waited
        }, "a picture that does not come: waited for")
      })
    },
    () => {
      // Before this view was made, the time is an earlier view's, or none.
      const over = waitedAt >= madeAt
      const after = waitedAt - madeAt
      check(!early && over && after >= 1425, "a picture that does not come: nothing until 1.5 s are over, then the wait is (" + (over ? after + " ms" : "not over") + ")")
      until(() => view.shown === 1, "a picture that does not come: faded in")
    },
    () => grab(seen => {
      check(view.revealed && !view.pictureShown && seen.drawn === seen.cells, "a picture that does not come: the theme's colour after 1.5 s (" + seen.drawn + " cells)")
      // The reader still waiting on the FIFO is let go.
      Quickshell.execDetached(ppmCommand(fifo))
      next()
    }),

    // A fade: shown only once the window has drawn a frame.
    () => {
      show({ backdrop: backdrop, fadeIn: true })
      check(view.backdropShown && !view.revealed, "a fade: not shown before the window's first frame")
      until(() => view.revealed, "a fade: shown after the window's first frame")
    },
    () => until(() => view.shown === 1, "a fade: faded in"),
    // Followed as it came: a look made once it was revealed comes late on a
    // loaded machine, and finds the fade already over. A fade is seen part
    // way, or takes its time; the picture put up at once is neither.
    () => {
      check(revealedAt > 0 && fullAt > 0 && (between || fullAt - revealedAt >= 100),
        "a fade: the picture comes in, not at once (" + (fullAt - revealedAt) + " ms" + (between ? ", seen part way" : "") + ")")
      next()
    },
    () => grab(seen => {
      check(seen.drawn === seen.cells && seen.right - seen.left > 60, "a fade: then the finished view (" + seen.drawn + " cells, " + Math.round(seen.left) + ", " + Math.round(seen.right) + ")")
      next()
    }),

    () => {
      console.log("DONE")
      Qt.quit()
    }
  ]

  function next() {
    if (step < steps.length) steps[step++]()
  }

  // Shown, or drawn in part, while a picture that does not come was waited
  // for.
  property bool early: false

  // Polls <ok> every 50 ms until it holds or a hundred looks pass; a check
  // either way. The deadline is the same for every look, and long: it is how
  // long a loaded machine may take (a fade's frames drawn in software,
  // there), not the check. What is about time is measured (waitedAt, madeAt),
  // and a fade followed as it comes (revealedAt, fullAt, between).
  Timer {
    id: poll
    interval: 50
    repeat: true
    property var ok: null
    // Looks left: a hundred, 5 s on an idle machine, longer on a loaded
    // one, whose ticks come late as its timers do.
    property int left: 0
    property string what: ""
    onTriggered: {
      const held = ok()
      if (!held && --left > 0) return
      stop()
      test.check(held, what)
      test.next()
    }
  }

  function until(ok, what) {
    poll.ok = ok
    poll.what = what
    poll.left = 100
    poll.restart()
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(next)
}
