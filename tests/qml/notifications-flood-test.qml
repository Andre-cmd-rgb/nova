// platform: wayland
// bus: session
// stub: bin/dbus-app dbus-app
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "lib"
import "plugins/notifications" as Notifications
import "plugins/notifications/components" as Parts
import "plugins/notifications/NotificationLogic.js" as Notes

// An app that floods the notifications, as any app on the session bus may, a
// Flatpak's too, against the service as the shell runs it, on a bus of the
// test's own with a stand-in app (stubs/dbus-app):
//
//   - a picture sent as data, which Quickshell holds (image://qsimage), loads
//     on the main thread, at once, in a toast on screen and in one made by
//     hand, and so does one that comes in place of a file; a file still
//     loads in the background. Quickshell's map of such pictures has no
//     lock, and loaded on Qt's image thread, one whose notification its
//     sender closed meanwhile was looked up there as the main thread took
//     it away (Util.loadsAsync);
//   - five notifications of 2048 by 2048 pixels, then each closed by the app,
//     as fast as the server answers, 8 times over: the shell goes on, and
//     every toast, its notification and its picture go (a picture asked for
//     once its notification has gone is a warning, which fails the run);
//   - eight critical notifications, which never run out: the newest five
//     show, and the other three wait below them as a count, made only as
//     those above them go;
//   - a critical notification, then five of normal urgency: the critical one
//     still shows, among the four newest, and the oldest normal one waits;
//   - twelve of low urgency at once (5 s each): all run out within 6 s of
//     the last, the seven waiting below the five too, but the newest, which
//     the pointer holds, and which runs out once let go. A toast's time
//     counted only while it showed started over as a newer one pushed it
//     below the five, and a stream of them never ran out;
//   - sixty critical ones: fifty wait at most, the oldest five going to the
//     history;
//   - a thousand critical ones, as fast as the server answers: the shell
//     keeps fifty-five toasts at most all the while, and never stalls for
//     long (tests/qml/run ends a test at 60 s: ten thousand have
//     tests/qml/notifications-ten-thousand-test.qml to themselves).
//
// A crash, or a hang, ends the run before DONE, which fails it.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property string svg: Quickshell.env("TEST_PLUGINS") + "/../../../icons/hicolor/scalable/apps/nova-calculator.svg"

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  property bool finished: false
  function finish() {
    finished = true
    for (const made of handMade) made.destroy()
    console.log("DONE")
    Qt.quit()
  }

  // The app's start, and 40 pictures of 16 MiB through the bus, take a
  // moment on a busy machine.
  Waiter {
    id: waiter
    seconds: 40
  }

  property QtObject fakeShell: QtObject {
    property var shellConfig: ({})
    function serviceFor(id) { return null }
  }
  property var service: null
  property Item stage: Item {}

  Component {
    id: maker
    Notifications.Service {}
  }

  // A toast made by hand, as a screen's window makes one.
  Component {
    id: card
    Parts.ToastCard {
      service: test.service
      index: 0
      originalId: 99
      timestamp: 7
      app: "Test"
      appIcon: ""
      summary: "Head"
      body: ""
      image: ""
      glyph: ""
      urgency: 1
      expireTimeout: 0
      buttons: ""
      progress: -1
    }
  }
  property var handMade: []
  function toast(image) {
    const made = card.createObject(stage, { image: image })
    handMade.push(made)
    return made
  }

  // A toast's picture.
  function photo(item) {
    for (const child of item.children) {
      if (child.status !== undefined && child.sourceSize !== undefined) return child
      const found = photo(child)
      if (found) return found
    }
    return null
  }

  // The screen's window of toasts, and the toasts made in it.
  function toastWindow() {
    for (const thing of service.resources) {
      if (thing.instances !== undefined) return thing.instances[0] ?? null
    }
    return null
  }
  function cardsIn(item) {
    let found = []
    for (const child of item.children) {
      if (child.stem !== undefined && child.answers !== undefined) found.push(child)
      else found = found.concat(cardsIn(child))
    }
    return found
  }
  function shownCards() {
    const window = toastWindow()
    return window && window.contentItem ? cardsIn(window.contentItem) : []
  }

  function idle() {
    return !service.files.busy && service.files.waiting.length === 0
  }

  // The stand-in app, run once for each step.
  property bool appDone: false
  Process {
    id: app
    stderr: StdioCollector { id: appErrors }
    onExited: code => {
      if (code !== 0 && !test.finished) {
        test.check(false, "the app sends its notifications (" + appErrors.text.trim() + ")")
        test.finish()
      }
      test.appDone = true
    }
  }
  function run(args) {
    appDone = false
    app.exec(["dbus-app"].concat(args))
  }

  // A file for a toast brought back to show, among the toasts' own copies.
  Process {
    id: copy
    property bool done: false
    onExited: done = true
  }

  property string sent: ""
  property var filed: null
  readonly property string flooded: "5 notifications of 2048 by 2048 pixels, each closed as soon as the 5 came, 8 times over: the shell goes on, and every toast and its notification goes"

  // An Image as every one that loads in the background is (tools/lint-patterns).
  property Image witness: Image {
    parent: test.stage
    sourceSize: Qt.size(17, 17)
    asynchronous: Util.loadsAsync(source)
  }

  property int step: 0
  readonly property var steps: [
    () => {
      service = maker.createObject(stage, { shell: fakeShell })
      // Once its sweep, which takes away a copy no toast names, is done.
      waiter.when(() => test.idle(), "the service starts", next)
    },
    () => {
      copy.exec(["sh", "-c", 'mkdir -p "$1" && cp "$2" "$1/back-image"', "sh", service.files.images, svg])
      run(["notify", "1", "normal", "64x32:256:4:ff0000ff"])
      waiter.when(() => copy.done && service.toasts.count === 1 && shownCards().length === 1, "a notification with a picture shows", next)
    },
    () => {
      sent = service.toasts.get(0).image
      check(sent.startsWith("image://qsimage/"), "its picture is one Quickshell holds: " + sent)
      const shown = photo(shownCards()[0])
      check(shown.status === Image.Ready && !shown.asynchronous, "the toast on screen loaded it on the main thread")
      const made = toast(sent)
      check(photo(made).status === Image.Ready, "a toast made with it has it loaded as it is made")
      filed = toast("file://" + service.files.images + "back-image")
      check(photo(filed).status === Image.Loading && photo(filed).asynchronous, "a file loads in the background")
      waiter.when(() => photo(filed).status === Image.Ready, "the file loads", next)
    },
    () => {
      filed.image = sent
      check(photo(filed).status === Image.Ready && photo(filed).implicitWidth > 0, "a toast whose file becomes a picture held has it at once")
      witness.source = "file://" + service.files.images + "back-image"
      waiter.when(() => witness.status === Image.Ready, "the file loads at a size of its own", next)
    },
    () => {
      // At a size no Image asked for before: not in Qt's cache.
      witness.source = sent
      check(witness.status === Image.Ready && !witness.asynchronous, "a picture held in place of a file is loaded at once, on the main thread")
      service.dismissAll()
      run(["flood", "8", "5", "2048x2048:8192:4:4080c0ff"])
      waiter.when(() => appDone && service.toasts.count === 0 && Object.keys(service.senders).length === 0 && idle(),
        flooded, () => {
          check(true, flooded)
          next()
        })
    },
    () => {
      run(["notify", "8", "critical", "48x48:192:4:00ff00ff"])
      waiter.when(() => appDone && service.toasts.count === 8 && shownCards().length === service.shownAtOnce,
        "eight critical notifications come", next)
    },
    () => {
      const shown = shownCards()
      check(service.shownAtOnce === 5 && shown.length === 5, "of eight critical toasts, five show: " + shown.length)
      check(shown.map(made => made.summary).join() === "critical 7,critical 6,critical 5,critical 4,critical 3",
        "the newest: " + shown.map(made => made.summary).join())
      check(shownWords("3 more notifications"), "and the other three wait below them as a count")
      service.dismiss(0)
      service.dismiss(0)
      waiter.when(() => shownCards().length === 5 && shownWords("1 more notification")
        && shownCards()[4].summary === "critical 1", "two dismissed, the next two show, and one waits", next)
    },
    () => {
      check(true, "two dismissed, the next two show, and one waits")
      service.dismissAll()
      waiter.when(() => service.toasts.count === 0 && shownCards().length === 0 && !shownWords("more notification", true),
        "all dismissed, none shows and none waits", () => {
          check(true, "all dismissed, none shows and none waits")
          next()
        })
    },
    () => {
      run(["notify", "1", "critical", "16x16:64:4:ff0000ff"])
      waiter.when(() => appDone && service.toasts.count === 1, "a critical notification comes", next)
    },
    () => {
      run(["notify", "5", "normal", "16x16:64:4:00ff00ff"])
      waiter.when(() => appDone && service.toasts.count === 6 && shownCards().length === 5, "five normal ones come after it", next)
    },
    () => {
      const shown = shownCards().map(made => made.summary).join()
      check(shown === "normal 4,normal 3,normal 2,normal 1,critical 0",
        "five newer normal toasts never push a critical one below the five: " + shown)
      check(shownWords("1 more notification"), "the oldest normal one waits")
      service.dismissAll()
      waiter.when(() => service.toasts.count === 0, "all dismissed", next)
    },
    () => {
      run(["notify", "12", "low", "16x16:64:4:0000ffff"])
      waiter.when(() => appDone && service.toasts.count === 12, "twelve low-urgency notifications come", next)
    },
    () => {
      lastCame = Date.now()
      heldStem = Notes.stem(service.toasts.get(0))
      service.hold(heldStem, true)
      waiter.seconds = 8
      waiter.when(() => service.toasts.count === 1, "twelve low-urgency toasts run out, the seven waiting too", () => {
        const took = Date.now() - lastCame
        check(took < 6000, "twelve low-urgency toasts at once all run out within 6 s of the last, the seven waiting too: " + took + " ms")
        check(Notes.stem(service.toasts.get(0)) === heldStem, "but the one the pointer is on")
        service.hold(heldStem, false)
        waiter.when(() => service.toasts.count === 0, "let go, it runs out with the time it had left", () => {
          check(true, "let go, it runs out with the time it had left")
          next()
        })
      })
    },
    () => {
      waiter.seconds = 40
      run(["notify", "60", "critical", "16x16:64:4:00ff00ff"])
      waiter.when(() => appDone && service.toasts.get(0)?.summary === "critical 59", "sixty critical notifications come", next)
    },
    () => {
      const summaries = []
      for (let i = 0; i < service.toasts.count; i++) summaries.push(service.toasts.get(i).summary)
      check(service.toasts.count === 55 && summaries[54] === "critical 5",
        "of sixty critical toasts, five show and fifty wait, the oldest five gone to the history: " + service.toasts.count + ", the oldest " + summaries[summaries.length - 1])
      check(shownWords("50 more notifications"), "the fifty said as a count")
      service.dismissAll()
      waiter.when(() => service.toasts.count === 0, "all dismissed", next)
    },
    () => {
      floodFrom = Date.now()
      longestGap = 0
      mostToasts = 0
      beat.lastBeat = Date.now()
      beat.running = true
      run(["notify", "1000", "critical", "1x1:4:4:ff0000ff"])
      waiter.seconds = 30
      waiter.when(() => appDone, "a thousand critical notifications come", () => {
        beat.running = false
        const took = Date.now() - floodFrom
        check(mostToasts <= 55 && service.toasts.count === 55, "a thousand critical notifications leave 55 toasts, never more: " + mostToasts + ", in " + took + " ms")
        check(longestGap < 2000, "and the shell never stalls for 2 s: " + longestGap + " ms at most")
        finish()
      })
    },
  ]

  // The flood's start, the longest the shell went without a beat, and the
  // most toasts it held, as it goes.
  property string heldStem: ""
  property real lastCame: 0
  property real floodFrom: 0
  property real longestGap: 0
  property int mostToasts: 0
  Timer {
    id: beat
    property real lastBeat: 0
    interval: 100
    repeat: true
    onTriggered: {
      const now = Date.now()
      test.longestGap = Math.max(test.longestGap, now - lastBeat)
      test.mostToasts = Math.max(test.mostToasts, test.service.toasts.count)
      lastBeat = now
    }
  }

  // Whether the screen's window shows these words (or words with them in,
  // with <part>) in a Text that is seen.
  function shownWords(words, part) {
    const window = toastWindow()
    const look = item => {
      for (const child of item.children) {
        if (!child.visible) continue
        if (child.text !== undefined && child.font !== undefined
          && (part ? String(child.text).indexOf(words) >= 0 : child.text === words)) return true
        if (look(child)) return true
      }
      return false
    }
    return window && window.contentItem ? look(window.contentItem) : false
  }

  function next() {
    steps[step++]()
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(next)
}
