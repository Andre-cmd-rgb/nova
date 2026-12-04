import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "Commons/Pictures.js" as Plan
import "plugins/bar/widgets/tray" as Tray

// Commons/Pictures.qml, the one way the shell loads a picture another
// program names, and the tray's icons through it. What is loaded as it is,
// copied first or not at all (Pictures.js); an icon looked up by a plain
// name alone; a tray icon that is a file, or kept in a folder of the app's
// (IconThemePath), shown from a copy, and a pipe there never opened: the
// icon provider would open it on the main thread, and the run would never
// end. The copies are emptied at the first run, and the oldest past
// <keep> go.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property string sent: home + "/sent"
  readonly property string pipe: sent + "/icon.png"
  readonly property string svg: Quickshell.env("TEST_PLUGINS") + "/../../../icons/hicolor/scalable/apps/nova-calculator.svg"
  readonly property string folder: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/pictures/"

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }
  function same(one, other) { return JSON.stringify(one) === JSON.stringify(other) }

  // <then> once <ready> holds, looked at every 50 ms; <what> fails after 5 s.
  function when(ready, what, then) {
    waiter.ready = ready
    waiter.what = what
    waiter.then = then
    waiter.left = 100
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
  property Item stage: Item {
    width: 100
    height: 100
    Tray.TrayGlyph { id: fileGlyph; width: 16; height: 16; source: test.fileIcon }
    Tray.TrayGlyph { id: folderGlyph; width: 16; height: 16; source: test.folderIcon }
    Tray.TrayGlyph { id: climbingGlyph; width: 16; height: 16; source: test.climbing }
  }
  function picture(glyph) {
    return glyph.children.find(child => child.status !== undefined)
  }

  // A pipe as an app's icon file, an app's folder of icons with a pipe and
  // a picture, and a copy left from a shell before.
  Process {
    id: setup
    command: ["sh", "-c", 'mkdir -p "$1/app" "$2" && mkfifo "$3" "$1/app/novatesttray.png" && cp "$4" "$1/app/novatesttray.svg" && cp "$4" "$1/photo.svg" && echo old >"$2/stale"',
      "sh", test.sent, test.folder, test.pipe, test.svg]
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
    check(same(["", "https://a/b.png", "http://a/b.png", "ftp://a/b", "relative/b.png", "image://other/x", "image://icon/../../etc/x",
      "image://icon/a b", "image://icon/a/b"].map(plan), Array(9).fill({ kind: "none" })),
      "nothing from the network, another provider, a relative path, nor an icon's name with more than a name in it")
    check(same(["/a/b.png", "file:///a/b%20c.png", "file://localhost/a.png", "file:///a.png?3#x", "image://icon//tmp/a.png", "image://icon//tmp/a.png?path=/b"].map(plan),
      [{ kind: "file", path: "/a/b.png" }, { kind: "file", path: "/a/b c.png" }, { kind: "file", path: "/a.png" }, { kind: "file", path: "/a.png" },
        { kind: "file", path: "/tmp/a.png" }, { kind: "file", path: "/tmp/a.png" }]),
      "a path, a file:// URL and the icon provider's path are files, copied first")
    check(same(["image://icon/firefox", "image://icon/firefox?fallback=web-browser", "image://icon/firefox?fallback=../x", "image://icon/tray?path=rel",
      "image://qsimage/3/1", "image://qspixmap/9", "data:image/png;base64,AA"].map(plan),
      ["image://icon/firefox", "image://icon/firefox?fallback=web-browser", "image://icon/firefox", "image://icon/tray",
        "image://qsimage/3/1", "image://qspixmap/9", "data:image/png;base64,AA"].map(url => ({ kind: "as-is", url }))),
      "an icon by a plain name, pixels Quickshell holds and a data: URL are loaded as they are")
    check(same([plan("image://icon/tray?path=/a"), plan("image://icon/tray?path=/a:/b:rel")],
      [{ kind: "icon", dirs: ["/a"], name: "tray" }, { kind: "icon", dirs: ["/a", "/b"], name: "tray" }]),
      "an icon in an app's folders: the theme's, else the file's copy")
    const file = plan("/a.png")
    check(Plan.key(file, 1) === Plan.key(file, 1) && Plan.key(file, 1) !== Plan.key(file, 2) && Plan.key(file) !== Plan.key(plan("/b.png")),
      "a copy is kept by its file and version")
    check(Pictures.icon("../../etc/x") === "" && Pictures.icon("a/b") === "" && Pictures.icon("") === "" && Pictures.icon(undefined) === ""
      && Pictures.icon("folder") === Quickshell.iconPath("folder", true),
      "an icon is looked up by a plain name alone, checked")
    setup.running = true
  }

  function made(code) {
    check(code === 0, "a pipe as an app's icon, a folder of its icons, and a copy left from before")
    fileIcon = "image://icon/" + pipe
    folderIcon = "image://icon/novatesttray?path=" + sent + "/app"
    climbing = "image://icon/" + "../".repeat(16) + pipe.slice(1, -".png".length)
    check(String(picture(fileGlyph).source) === "" && String(picture(folderGlyph).source) === "" && String(picture(climbingGlyph).source) === "",
      "a tray icon that is a file is not loaded before its copy is made, nor one that climbs out of the theme")
    when(() => picture(folderGlyph).status === Image.Ready, "an app's icon from its folder is shown", shown)
  }

  function shown() {
    check(String(picture(folderGlyph).source).startsWith("file://" + folder),
      "an app's icon in its own folder is shown from a copy, past a pipe of its name there")
    check(String(picture(fileGlyph).source) === "" && String(picture(climbingGlyph).source) === "",
      "  and a pipe as the icon's file gets none")
    counter.running = true
    when(() => counter.count >= 0, "the copies are counted", counted)
  }

  function counted() {
    check(counter.count === 1, "the first run empties what a shell before left")
    // More than are kept, each a picture of its own, and none asked for
    // again: the tray's let go.
    fileIcon = ""
    folderIcon = ""
    for (let i = 0; i < Pictures.keep + 8; i++) Pictures.safe(sent + "/photo.svg", i)
    when(() => Pictures.order.length === Pictures.keep && Pictures.dropped.length === 9, "the oldest past the kept go", () => {
      check(Pictures.made[Plan.key(Plan.plan(sent + "/photo.svg"), 0)] === undefined
        && Pictures.made[Plan.key(Plan.plan(sent + "/photo.svg"), Pictures.keep + 7)] !== "",
        "the oldest past those kept are let go, the newest kept")
      Pictures.safe(sent + "/photo.svg", "one more")
      when(() => Pictures.dropped.length === 1 && !Pictures.copier.running, "a run after", () => {
        counter.count = -1
        counter.running = true
        when(() => counter.count >= 0, "the copies are counted again", () => {
          check(counter.count === Pictures.keep + 1, "  and their copies removed at the next run")
          end()
        })
      })
    })
  }

  // A pipe opened would hold the quit, and the run would never end.
  function end() {
    console.log("DONE")
    Qt.quit()
  }
}
