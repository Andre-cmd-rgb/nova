// stub: bin/curl curl
// stub: bin/busctl unmetered
// warns: /nonexistent/nova-picture-copy
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "Commons/Pictures.js" as Plan
import "plugins/bar/widgets/tray" as Tray

// Commons/Pictures.qml, the one way the shell loads a picture another
// program names, and the tray's icons through it. What is loaded as it is,
// copied first or not at all (Pictures.js): nothing of a data: URL, whose
// SVG may name a file; an icon looked up by a plain name alone; a tray icon
// that is a file, or kept in a folder of the app's (IconThemePath), shown
// from a copy, a pipe there never opened, nor one an SVG icon names (drawn
// as a PNG): the icon provider would open it on the main thread, and the
// run would never end. A tray icon with no picture shows its app's initial.
// The copies are emptied at the first run, and the oldest past <keep> go,
// but never one on screen. A picture at an https address, where the caller
// asks for one from the web, is fetched in a run of its own (by curl, faked
// here: tests/qml/stubs/curl), so that a slow server holds up no file's
// copy, the newest asked for alone, and one that failed is tried again
// after a while. A run that cannot start is tried again, each job alone,
// and then refused. A path or an app's folder is no longer than the command
// line takes, in bytes: a tray icon whose folders were would take another
// app's copy down with its run (E2BIG).
// A thumbnail (a picker's) is of a file alone, drawn in a run of its own,
// and goes once nothing on screen shows it. A picture is asked for as the
// shell asks, by a binding (asking, below): one no binding asks for any
// more is not waited on, so that an app changing its icon 300 times holds
// up no other's.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property string sent: home + "/sent"
  readonly property string pipe: sent + "/icon.png"
  readonly property string svg: Quickshell.env("TEST_PLUGINS") + "/../../../icons/hicolor/scalable/apps/nova-calculator.svg"
  readonly property string folder: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/pictures/"
  // A PNG of one pixel.
  readonly property string png: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
  // An SVG whose picture is the pipe.
  readonly property string naming: '<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="16" height="16">'
    + '<rect width="16" height="16" fill="red"/><image width="16" height="16" xlink:href="' + pipe + '"/></svg>'

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }
  function same(one, other) { return JSON.stringify(one) === JSON.stringify(other) }

  // <then> once <ready> holds, looked at every 50 ms; <what> fails after
  // <seconds>, 5 by default.
  function when(ready, what, then, seconds) {
    waiter.ready = ready
    waiter.what = what
    waiter.then = then
    waiter.left = (seconds || 5) * 20
    waiter.restart()
  }
  Timer {
    id: waiter
    property var ready: null
    property var then: null
    property string what: ""
    property int left: 0
    interval: 50
    repeat: true
    onTriggered: {
      if (ready()) {
        stop()
        then()
      } else if (--left <= 0) {
        stop()
        test.check(false, what)
        test.end()
      }
    }
  }

  // Tray icons as Quickshell hands them over.
  property string fileIcon: ""
  property string folderIcon: ""
  property string climbing: ""
  property string drawnIcon: ""
  property Item stage: Item {
    width: 100
    height: 100
    Tray.TrayGlyph { id: fileGlyph; width: 16; height: 16; source: test.fileIcon; name: "pipe" }
    Tray.TrayGlyph { id: folderGlyph; width: 16; height: 16; source: test.folderIcon }
    Tray.TrayGlyph { id: climbingGlyph; width: 16; height: 16; source: test.climbing }
    Tray.TrayGlyph { id: drawnGlyph; width: 16; height: 16; source: test.drawnIcon }
    Tray.TrayGlyph { id: unthemedGlyph; width: 16; height: 16; source: "image://icon/nova-no-such-icon?fallback=nova-nor-this"; name: "zed" }
  }
  function picture(glyph) {
    return glyph.children.find(child => child.status !== undefined)
  }

  // What the test asks for, as a picture on screen asks: each an Image
  // whose source is Pictures.safe(...), there while it is in <asking>.
  property var asking: []
  property Item askers: Item {
    Repeater {
      model: test.asking
      Image {
        required property var modelData
        source: Pictures.safe(modelData.source, modelData.version, modelData.options)
      }
    }
  }
  function photo(version) {
    return { source: sent + "/photo.svg", version: version }
  }
  function photoKey(version) {
    return Plan.key(Plan.plan(sent + "/photo.svg"), version)
  }
  function initial(glyph) {
    return glyph.children.find(child => child.text !== undefined)
  }

  // A pipe as an app's icon file, an app's folder of icons with a pipe and
  // a picture, an SVG icon whose picture is the pipe, a copy left from a
  // shell before, a picture on the web as the faked curl serves it, and a
  // PNG of 256 by 256.
  Process {
    id: setup
    command: ["sh", "-c", 'mkdir -p "$1/app" "$2" "$5" && mkfifo "$3" "$1/app/novatesttray.png" && cp "$4" "$1/app/novatesttray.svg" && cp "$4" "$1/photo.svg" && echo old >"$2/stale"'
      + ' && echo "$6" | base64 -d >"$5/slow.png" && printf "%s" "$7" >"$1/naming.svg" && vips black "$1/big.png" 256 256',
      "sh", test.sent, test.folder, test.pipe, test.svg, test.home + "/web", test.png, test.naming]
    onExited: code => test.made(code)
  }
  Process {
    id: counter
    property int count: -1
    command: ["sh", "-c", 'ls -A "$1" | wc -l', "sh", test.folder]
    stdout: StdioCollector { onStreamFinished: counter.count = Number(text.trim()) }
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(rules)

  function rules() {
    const plan = source => Plan.plan(source)
    const dataSvg = "data:image/svg+xml," + encodeURIComponent(naming)
    check(same(["", "https://a/b.png", "http://a/b.png", "ftp://a/b", "relative/b.png", "image://other/x", "image://icon/../../etc/x",
      "image://icon/a b", "image://icon/a/b", "data:image/png;base64,AA", dataSvg, "/" + "a".repeat(4096), "image://icon/" + "a".repeat(256)].map(plan),
      Array(13).fill({ kind: "none" })),
      "nothing from the network, a data: URL, another provider, a relative path, a path or a name too long, nor an icon's name with more than a name in it")
    check(same(["/a/b.png", "file:///a/b%20c.png", "file://localhost/a.png", "file:///a.png?3#x", "image://icon//tmp/a.png", "image://icon//tmp/a.png?path=/b"].map(plan),
      [{ kind: "file", path: "/a/b.png" }, { kind: "file", path: "/a/b c.png" }, { kind: "file", path: "/a.png" }, { kind: "file", path: "/a.png" },
        { kind: "file", path: "/tmp/a.png" }, { kind: "file", path: "/tmp/a.png" }]),
      "a path, a file:// URL and the icon provider's path are files, copied first")
    check(same(["image://icon/firefox", "image://icon/firefox?fallback=web-browser", "image://icon/firefox?fallback=../x", "image://icon/tray?path=rel",
      "image://qsimage/3/1", "image://qspixmap/9"].map(plan),
      ["image://icon/firefox", "image://icon/firefox?fallback=web-browser", "image://icon/firefox", "image://icon/tray",
        "image://qsimage/3/1", "image://qspixmap/9"].map(url => ({ kind: "as-is", url }))),
      "an icon by a plain name and pixels Quickshell holds are loaded as they are")
    const many = Array.from({ length: 20 }, (_, i) => "/d" + i).join(":")
    const euros = n => "/" + "\u20ac".repeat(n)
    check(same([plan(euros(1365)), plan(euros(1366)), plan("image://icon/tray?path=" + euros(1365) + ":" + euros(1366))],
      [{ kind: "file", path: euros(1365) }, { kind: "none" }, { kind: "icon", dirs: [euros(1365)], name: "tray" }]),
      "a path, or an app's folder, of 4096 bytes at most, a character as many as UTF-8 takes")
    check(same([plan("image://icon/tray?path=/a"), plan("image://icon/tray?path=/a:/b:rel")],
      [{ kind: "icon", dirs: ["/a"], name: "tray" }, { kind: "icon", dirs: ["/a", "/b"], name: "tray" }])
      && plan("image://icon/tray?path=" + many).dirs.length === 16,
      "an icon in an app's folders, 16 of them at most: the theme's, else the file's copy")
    const web = source => Plan.plan(source, { web: true })
    check(same(["https://a/b.png", "https://a/b c", "http://a/b.png", "HTTPS://a/b.png", "https://" + "a".repeat(2041)].map(web),
      [{ kind: "web", url: "https://a/b.png" }].concat(Array(4).fill({ kind: "none" })))
      && Plan.key(web("https://a/b.png"), 1) === Plan.key(web("https://a/b.png"), 2),
      "from the web, where asked: an https address alone, one picture whatever the version")
    const file = plan("/a.png")
    check(Plan.key(file, 1) === Plan.key(file, 1) && Plan.key(file, 1) !== Plan.key(file, 2) && Plan.key(file) !== Plan.key(plan("/b.png")),
      "a copy is kept by its file and version")
    const thumb = (source, px) => Plan.plan(source, { thumb: px })
    check(same([thumb("/a.png", 88), thumb("file:///a%20b.svg", 87.5), thumb("https://a/b.png", 88), thumb("image://icon/firefox", 88),
      thumb("image://icon//a.png", 88), thumb("/a.png", 0), thumb("/a.png", 4097), thumb("/a.png", "x")],
      [{ kind: "thumb", path: "/a.png", px: 88 }, { kind: "thumb", path: "/a b.svg", px: 88 }, { kind: "none" }, { kind: "none" },
        { kind: "thumb", path: "/a.png", px: 88 }].concat(Array(3).fill({ kind: "none" })))
      && Plan.key(thumb("/a.png", 88), 1) !== Plan.key(thumb("/a.png", 44), 1) && Plan.key(thumb("/a.png", 88), 1) !== Plan.key(file, 1),
      "a thumbnail is of a file alone, 1 to 4096 px a side, rounded up, and kept apart from the file's copy and another size's")
    const room = (source, px, options) => Plan.plan(source, Object.assign({ room: px }, options || {}))
    check(same([room("/a.png", 15.2), room("image://icon/tray?path=/a", 16), room("https://a/b.png", 64, { web: true }), room("https://a/b.png", 64),
      room("image://icon/firefox", 16), room("image://qsimage/3/1", 16), room("/a.png", 0), room("/a.png", 4097), room("/a.png", "x")],
      [{ kind: "file", path: "/a.png", px: 16 }, { kind: "icon", dirs: ["/a"], name: "tray", px: 16 }, { kind: "web", url: "https://a/b.png", px: 64 },
        { kind: "none" }, { kind: "as-is", url: "image://icon/firefox" }, { kind: "as-is", url: "image://qsimage/3/1" }].concat(Array(3).fill({ kind: "none" })))
      && Plan.key(room("/a.png", 16), 1) !== Plan.key(room("/a.png", 32), 1) && Plan.key(room("/a.png", 16), 1) !== Plan.key(file, 1)
      && Plan.key(room("https://a/b.png", 64, { web: true })) !== Plan.key(web("https://a/b.png")),
      "a file's, an app's icon's or an address's picture for a room is for 1 to 4096 px a side, rounded up, kept apart from another room's and from none's")
    check(Pictures.icon("../../etc/x") === "" && Pictures.icon("a/b") === "" && Pictures.icon("") === "" && Pictures.icon(undefined) === ""
      && Pictures.icon("folder") === Quickshell.iconPath("folder", true),
      "an icon is looked up by a plain name alone, checked")
    check(Pictures.safe(dataSvg) === "", "  and a data: URL loads nothing")
    setup.running = true
  }

  function made(code) {
    check(code === 0, "a pipe as an app's icon, a folder of its icons, an SVG naming the pipe, and a copy left from before")
    fileIcon = "image://icon/" + pipe
    folderIcon = "image://icon/novatesttray?path=" + sent + "/app"
    climbing = "image://icon/" + "../".repeat(16) + pipe.slice(1, -".png".length)
    drawnIcon = "image://icon/" + sent + "/naming.svg"
    check(String(picture(fileGlyph).source) === "" && String(picture(folderGlyph).source) === "" && String(picture(climbingGlyph).source) === "",
      "a tray icon that is a file is not loaded before its copy is made, nor one that climbs out of the theme")
    check(!initial(fileGlyph).visible && !initial(folderGlyph).visible, "  and shows no initial while its copy is made")
    when(() => picture(folderGlyph).status === Image.Ready && picture(drawnGlyph).status === Image.Ready, "an app's icon from its folder is shown", shown)
  }

  function shown() {
    check(String(picture(folderGlyph).source).startsWith("file://" + folder + Pictures.mark + "-"),
      "an app's icon in its own folder is shown from a copy named for this shell, past a pipe of its name there")
    check(String(picture(drawnGlyph).source).startsWith("file://" + folder),
      "an SVG icon that names a pipe is shown from a copy drawn as a PNG, and the pipe never opened")
    check(String(picture(fileGlyph).source) === "" && String(picture(climbingGlyph).source) === "",
      "  and a pipe as the icon's file gets none")
    check(initial(fileGlyph).visible && initial(fileGlyph).text === "P" && !initial(folderGlyph).visible,
      "a tray icon with no picture shows its app's initial in its place")
    check(String(picture(unthemedGlyph).source) === "" && initial(unthemedGlyph).visible && initial(unthemedGlyph).text === "Z",
      "  and so does one named for an icon the theme lacks, not Quickshell's purple placeholder")
    counter.running = true
    when(() => counter.count >= 0, "the copies are counted", counted)
  }

  function counted() {
    check(counter.count === 2, "the first run empties what a shell before left")
    // More than are kept, each a picture of its own, and none asked for
    // again; the folder's icon still on screen.
    const kept = String(picture(folderGlyph).source)
    fileIcon = ""
    drawnIcon = ""
    const many = Array.from({ length: Pictures.keep + 8 }, (_, i) => i)
    asking = many.map(photo)
    // Forty SVGs drawn, in three runs: a while on a busy machine.
    when(() => many.every(i => Pictures.made[photoKey(i)] !== undefined) && !Pictures.copier.running, "forty pictures on screen are copied", () => {
      check(many.every(i => Pictures.made[photoKey(i)] !== "") && Pictures.order.length === Pictures.keep + 9,
        "more pictures on screen than are kept are copied, and kept while there")
      asking = [photo("one more")]
      when(() => Pictures.made[photoKey("one more")] !== undefined && !Pictures.copier.running, "a run once they are gone", () => {
        check(Pictures.order.length === Pictures.keep && Pictures.made[photoKey(0)] === undefined && Pictures.made[photoKey(Pictures.keep + 7)] !== "",
          "once off screen, the oldest past those kept are let go, the newest kept")
        check(String(picture(folderGlyph).source) === kept && picture(folderGlyph).status === Image.Ready,
          "  but not a picture on screen, however old")
        const dropped = Pictures.dropped.length
        asking = [photo("one more"), photo("two more")]
        when(() => Pictures.made[photoKey("two more")] !== undefined && !Pictures.copier.running, "a run after", () => {
          counter.count = -1
          counter.running = true
          when(() => counter.count >= 0, "the copies are counted again", () => {
            check(dropped > 0 && Pictures.dropped.length === 1 && counter.count === Pictures.keep + 1, "  and their copies removed at the next run")
            asking = []
            lanes()
          })
        })
      })
    }, 15)
  }

  // A file asked for while a slow server is being asked: copied before the
  // address's run ends.
  function lanes() {
    const address = "https://1.1.1.1/slow.png"
    asking = [{ source: address, version: 0, options: { web: true } }]
    when(() => Pictures.fetcher.running, "the address is being fetched", () => {
      asking = asking.concat([photo("during")])
      when(() => Pictures.made[Plan.key(Plan.plan(sent + "/photo.svg"), "during")] !== undefined, "a file asked for meanwhile is copied", () => {
        check(Pictures.fetcher.running && Pictures.made[Plan.key(Plan.plan(sent + "/photo.svg"), "during")] !== "",
          "a file asked for while an address is fetched is copied before the fetch ends")
        when(() => !Pictures.fetcher.running, "the fetch ends", () => {
          check(String(Pictures.safe(address, 1, { web: true })).startsWith("file://" + folder), "  and the address's picture is a copy")
          asking = []
          newest()
        })
      })
    })
  }

  // A player skipped through three tracks while a cover is fetched: the
  // newest alone is fetched next. One that is not there is refused, until
  // asked for again once a failure is old enough to try again.
  function cover(address) {
    return { source: address, version: 0, options: { web: true } }
  }
  function newest() {
    const at = name => "https://1.1.1.1/" + name
    const key = Plan.key(Plan.plan(at("missing.png"), { web: true }))
    asking = [cover(at("slow-first.png"))]
    when(() => Pictures.fetcher.running, "a slow address is being fetched", () => {
      asking = [cover(at("skipped-1.png"))]
      asking = [cover(at("skipped-2.png"))]
      asking = [cover(at("missing.png"))]
      when(() => Pictures.made[key] !== undefined && !Pictures.fetcher.running, "the newest address is answered", refetched)
    })
  }

  function refetched() {
    const at = name => "https://1.1.1.1/" + name
    const key = Plan.key(Plan.plan(at("missing.png"), { web: true }))
    check(Pictures.made[key] === "" && Pictures.made[Plan.key(Plan.plan(at("skipped-1.png"), { web: true }))] === undefined
        && Pictures.made[Plan.key(Plan.plan(at("skipped-2.png"), { web: true }))] === undefined,
      "of the addresses asked for during a fetch, the newest alone is fetched next")
    check(Pictures.safe(at("missing.png"), 1, { web: true }) === "" && Object.keys(Pictures.asked).length === 0,
      "an address that failed is not fetched again at once")
    // Its failure old enough while the cover is still asked for: asked
    // again, and fetched. -1, not 0: a failure from this same millisecond
    // is 0 ms old, which is not more than 0 (CI run 47561799195).
    Pictures.retryAfter = -1
    Pictures.safe(at("missing.png"), 2, { web: true })
    Pictures.retryAfter = 120000
    check(Pictures.waiting(at("missing.png"), 2, { web: true }), "  but once its failure is old enough")
    when(() => !Pictures.waiting(at("missing.png"), 2, { web: true }) && !Pictures.fetcher.running, "the address is fetched again", () => {
      asking = []
      unstarted()
    })
  }

  // A run that cannot start: its jobs are asked again a second later, and
  // refused after the third.
  function unstarted() {
    const key = Plan.key(Plan.plan(sent + "/photo.svg"), "unstarted")
    const began = Date.now()
    Pictures.program = "/nonexistent/nova-picture-copy"
    asking = [photo("unstarted")]
    when(() => Pictures.made[key] !== undefined, "a run that cannot start is answered", () => {
      const took = Date.now() - began
      Pictures.program = "nova-picture-copy"
      check(Pictures.made[key] === "" && took >= 1900, "a run that cannot start is tried again, and its jobs refused after the third (" + took + " ms)")
      asking = []
      thumbs()
    })
  }

  // A thumbnail asked for once, and not again: drawn in a run of its own,
  // then let go at the next run, however few copies there are.
  property bool thumbnailed: false
  property bool copied: false
  Connections {
    target: Pictures.thumbnailer
    function onRunningChanged() { if (Pictures.thumbnailer.running) test.thumbnailed = true }
  }
  Connections {
    target: Pictures.copier
    function onRunningChanged() { if (Pictures.copier.running) test.copied = true }
  }
  function thumbs() {
    thumbnailed = false
    copied = false
    const key = Plan.key(Plan.plan(sent + "/photo.svg", { thumb: 24 }), "thumb")
    asking = [{ source: sent + "/photo.svg", version: "thumb", options: { thumb: 24 } }]
    when(() => Pictures.made[key] !== undefined && !Pictures.thumbnailer.running, "the thumbnail is drawn", () => {
      const made = Pictures.files[key]
      check(thumbnailed && !copied && Pictures.made[key] === "file://" + made, "a thumbnail is drawn into a copy in a run of its own")
      asking = [photo("after the thumbnail")]
      when(() => Pictures.made[photoKey("after the thumbnail")] !== undefined, "a run after", () => {
        check(Pictures.made[key] === undefined && Pictures.dropped.indexOf(made) >= 0, "  and let go once no picture on screen shows it")
        asking = []
        rooms()
      })
    })
  }

  // A picture of 256 px a side for a room of 16: past twice the room, its
  // copy is drawn no larger than the room. The probe has no sourceSize, so
  // that its size is the copy's own.
  property string bigIcon: ""
  property Item probeStage: Item {
    Image { id: probe }
    Tray.TrayGlyph { id: bigGlyph; width: 16; height: 16; source: test.bigIcon }
  }
  function rooms() {
    const options = { room: 16 }
    const key = Plan.key(Plan.plan(sent + "/big.png", options), "room")
    asking = [{ source: sent + "/big.png", version: "room", options: options }]
    when(() => Pictures.made[key] !== undefined && !Pictures.copier.running, "the picture for a room is copied", () => {
      probe.source = Pictures.made[key]
      when(() => probe.status === Image.Ready, "the copy for a room is loaded", () => {
        check(probe.implicitWidth === 16 && probe.implicitHeight === 16,
          "a picture past twice its room is copied drawn no larger than the room (" + probe.implicitWidth + " by " + probe.implicitHeight + ")")
        probe.source = ""
        asking = []
        trayRoom()
      })
    })
  }

  // A tray icon that is that file, on 16 px: shown from a copy drawn no
  // larger than its pixels.
  function trayRoom() {
    bigIcon = "image://icon/" + sent + "/big.png"
    when(() => picture(bigGlyph).status === Image.Ready, "the big tray icon is shown", () => {
      probe.source = picture(bigGlyph).source
      when(() => probe.status === Image.Ready, "the big tray icon's copy is loaded", () => {
        check(String(picture(bigGlyph).source).startsWith("file://" + folder) && probe.implicitWidth === 16 && probe.implicitHeight === 16,
          "a tray icon whose file is past twice its pixels is shown from a copy drawn no larger (" + probe.implicitWidth + " by " + probe.implicitHeight + ")")
        probe.source = ""
        bigIcon = ""
        tooLong()
      })
    })
  }

  // A tray icon whose folders are 16 of 4095 three-byte characters, 196
  // KiB in all, past what one word of a command line may be (128 KiB),
  // asked for with a file: the file is copied.
  property string tooLongIcon: ""
  property Item tooLongStage: Item {
    Image { id: innocent }
    Tray.TrayGlyph { width: 16; height: 16; source: test.tooLongIcon }
  }
  function tooLong() {
    tooLongIcon = "image://icon/evilapp?path=" + Array(16).fill("/" + "\u20ac".repeat(4095)).join(":")
    innocent.source = Qt.binding(() => Pictures.safe(sent + "/photo.svg", "beside a long one"))
    when(() => innocent.status === Image.Ready, "a file asked for with a tray icon of too long folders is copied", () => {
      check(true, "a file asked for with a tray icon of too long folders is copied")
      alone()
    })
  }

  // A run of three that cannot start: each is tried again in a run of its
  // own.
  property var runs: []
  Connections {
    target: Pictures.copier
    function onCommandChanged() { test.runs = test.runs.concat([Pictures.copier.jobs.length]) }
  }
  function alone() {
    const keys = ["a", "b", "c"].map(version => photoKey("alone " + version))
    runs = []
    Pictures.program = "/nonexistent/nova-picture-copy"
    asking = ["a", "b", "c"].map(version => photo("alone " + version))
    when(() => runs.length >= 2, "a run that cannot start is tried again", () => {
      Pictures.program = "nova-picture-copy"
      check(runs[0] === 3 && runs[1] === 1, "a run of three that cannot start is tried again a job at a time (" + runs.join(" ") + ")")
      when(() => keys.every(key => Pictures.made[key] !== undefined), "the three are answered", () => {
        check(keys.every(key => Pictures.made[key] !== "") && runs.slice(1).every(n => n === 1), "  and each copied in a run of its own")
        asking = []
        flood()
      }, 10)
    })
  }

  // One app's tray icon changes its file 300 times, a new path each time
  // (none there), then another app's is asked for: copied within a run or
  // two, not after the hundreds of pictures no longer shown.
  property int floods: 0
  property int countAtAsk: 0
  Timer {
    id: flooder
    interval: 1
    repeat: true
    onTriggered: {
      test.asking = [test.photo("on screen"), { source: test.sent + "/gone-" + test.floods + ".png", version: 0 }]
      if (++test.floods === 300) {
        stop()
        test.countAtAsk = Pictures.count
        test.asking = test.asking.concat([test.photo("the other app's")])
        test.when(() => Pictures.made[test.photoKey("the other app's")] !== undefined, "another app's icon after a flood is copied", () => {
          const runs = Pictures.count - test.countAtAsk
          test.check(Pictures.made[test.photoKey("the other app's")] !== "" && runs <= 2 * Pictures.batch,
            "another app's icon is copied after a flood of icons no longer shown, within two runs (" + runs + " copies)")
          test.end()
        }, 15)
      }
    }
  }
  function flood() {
    floods = 0
    flooder.start()
  }

  // A pipe opened would hold the quit, and the run would never end.
  function end() {
    console.log("DONE")
    Qt.quit()
  }
}
