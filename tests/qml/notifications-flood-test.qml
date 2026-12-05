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
//     those above them go.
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
          finish()
        })
    },
  ]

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
