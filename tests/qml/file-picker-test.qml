// platform: wayland
// warns: PeerClosedError
// warns: QWaylandTextInputv3
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/file-picker/FilePickerModel.js" as Model

// Nova's file picker, as nova-sessiond talks to it on its socket: a pick for
// each mode, answered with the exact line the backend reads, and the window
// driven as a person would, by clicks and keys: choosing, the filter and the
// name's extension, the question on replacing a file, a new folder, hidden
// files, the location field, a pick cancelled and one the backend ends; and
// the rules in FilePickerModel.js, apart.
ShellRoot {
  id: test

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  // By its address, as the shell makes a service: a folder with a hyphen in
  // its name is no module's, and no import can name it.
  Loader {
    id: loader
    source: "file://" + Quickshell.env("TEST_PLUGINS") + "/file-picker/FilePicker.qml"
  }
  readonly property var picker: loader.item

  readonly property string socket: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/file-picker.sock"
  readonly property string home: Quickshell.env("HOME")
  readonly property string scratch: home + "/scratch"

  property var heardA: []
  property real sentAt: 0
  property var heardB: []
  property int heardBefore: 0
  property string before: ""

  Socket {
    id: appA
    path: test.socket
    parser: SplitParser { onRead: data => test.heardA = test.heardA.concat([data]) }
  }

  Socket {
    id: appB
    path: test.socket
    parser: SplitParser { onRead: data => test.heardB = test.heardB.concat([data]) }
  }

  function say(app, object) {
    app.write((typeof object === "string" ? object : JSON.stringify(object)) + "\n")
    app.flush()
  }

  // The scratch folder: what a person's home might hold. A real 1x1 picture
  // is one of its files, for the thumbnail.
  Process {
    id: making
    running: true
    workingDirectory: test.home
    command: ["sh", "-c", [
      "mkdir -p many crafted .local/share/notes && echo t > .local/share/notes/todo.md && ln -sfn .local/share/notes Notes",
      "mkdir -p pair .local/share/keys && echo k > .local/share/keys/key.txt && ln -sfn ../.local/share/notes/todo.md pair/a.md && ln -sfn ../.local/share/keys/key.txt pair/b.txt",
      "mkdir -p Documents Downloads/2026 && echo r > Documents/report.txt && ln -sfn ../Documents Downloads/Exports && ln -sfn 2026 Downloads/latest",
      "(cd crafted && for i in 1 2 3 4; do : > \"bcdefghijk$i$(printf 'a%.0s' $(seq 240))\"; done)",
      "mkdir -p slow && (cd slow && a=$(printf 'a%.0s' $(seq 240)) && i=10000 && while [ $i -lt 13000 ]; do : > \"bcdefghijk$i$a\"; i=$((i + 1)); done)",
      "(cd many && i=0 && while [ $i -lt 1000 ]; do i=$((i + 1)); : > \"Quarterly report for the board 2026 part $i.pdf\"; done)",
      "mkdir -p scratch/docs scratch/empty scratch/locked scratch/Pictures",
      "cd scratch",
      "echo a > a.txt; echo bb > b.txt; echo pdf > report.pdf; echo md > notes.md; echo h > .hidden.txt; echo w > 'we#ird?%.txt'",
      "echo i > docs/inner.txt",
      "printf 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP43+AAAARBAcAM0e2RAAAAAElFTkSuQmCC' | base64 -d > Photo.PNG",
      "chmod 000 locked"
    ].join("; ")]
    onExited: test.made = true
  }
  property bool made: false

  // So that the scratch home can be removed afterwards.
  Process {
    id: unlock
    command: ["chmod", "755", test.scratch + "/locked"]
  }

  // Files made in the folders as a test goes.
  Process {
    id: toucher
    workingDirectory: test.home
  }
  function touch(script) {
    toucher.command = ["sh", "-c", script]
    toucher.running = true
  }

  // How many of the commands that read or watch a folder for a window
  // (FolderList.qml) are alive: this test's processes, whatever their
  // parent now is, found by the runtime folder in their environment, which
  // no other test has (the home's path is the tests' before it too, and a
  // command one of them left running has it).
  property int listers: -1
  Process {
    id: listerCount
    command: ["sh", "-c", "n=0; for e in $(grep -lxzF \"XDG_RUNTIME_DIR=$XDG_RUNTIME_DIR\" /proc/[0-9]*/environ 2>/dev/null); do "
      + "p=${e%/environ}; p=${p#/proc/}; [ \"$p\" = $$ ] && continue; "
      + "case $(cat /proc/$p/comm 2>/dev/null) in find|head|sort|setpriv|sleep|stat) n=$((n + 1)) ;; "
      + "sh) case $(tr '\\0' '\\n' < /proc/$p/cmdline 2>/dev/null | sed -n 4p) in nova-folder*) n=$((n + 1)) ;; esac ;; esac; done; echo $n"]
    stdout: StdioCollector { onStreamFinished: test.listers = Number(this.text.trim()) }
  }
  function countListers() {
    test.listers = -1
    listerCount.running = true
  }

  // The shell's threads: Qt's list read in threads of its own, and kept
  // them while it read (recheck181).
  property int threads: -1
  property int threadsBefore: -1
  Process {
    id: threadCount
    command: ["sh", "-c", "ls /proc/$PPID/task | wc -l"]
    stdout: StdioCollector { onStreamFinished: test.threads = Number(this.text.trim()) }
  }
  function countThreads() {
    test.threads = -1
    threadCount.running = true
  }

  // Twelve picks of a folder slow to filter, each closed as soon as its
  // window is there (recheck181's S5).
  property int cycles: 0
  function cycle() {
    return [
      function () { appA.connected = true },
      function () { return appA.connected },
      function () { say(appA, pick({ folder: test.home + "/slow", filters: [{ name: "Slow", globs: test.slowGlobs }] })) },
      function () { return !!win() },
      function () { win().cancel() },
      function () { return !picker.window && !appA.connected },
      function () {
        test.cycles++
        if (test.cycles < 12) test.steps = [function () {}].concat(test.cycle(), test.steps.slice(1))
      }
    ]
  }

  // 512 globs of one "*" and 31 letters each, within every rule, and a
  // name's end each matches.
  readonly property var slowGlobs: {
    var letters = "bcdefghijk", globs = [], run = "a".repeat(28)
    for (var x = 0; x < 10; x++) for (var y = 0; y < 10; y++) for (var z = 0; z < 10; z++)
      if (globs.length < 512) globs.push("*" + run + letters[x] + letters[y] + letters[z])
    return globs
  }
  readonly property string slowEnd: "a".repeat(28) + "bcd"

  // The gaps counted afresh once the window asked for next is made: its
  // making is no part of what its list costs.
  property bool armed: false
  Connections {
    target: test.picker
    function onWindowChanged() {
      if (!test.armed || !test.picker.window) return
      test.armed = false
      test.gapStart()
    }
  }

  function gapStart() {
    test.gapFrom = Date.now()
    test.gapLast = test.gapFrom
    test.gapWorst = 0
    gapTimer.running = true
  }

  function win() { return picker.window }

  function key(code, text, modifiers) {
    var event = { key: code, text: text || "", modifiers: modifiers || Qt.NoModifier, accepted: false }
    var took = win().handleKey(event)
    return took
  }

  function rowOf(name) {
    var w = win()
    for (var i = 0; i < w.count(); i++) if (w.nameAt(i) === name) return i
    return -1
  }

  function names() {
    var w = win()
    var all = []
    for (var i = 0; i < w.count(); i++) all.push(w.nameAt(i))
    return all.join(",")
  }

  // 64 names to save, as many as the window lists.
  readonly property var sixtyFour: {
    var all = []
    for (var i = 0; i < 64; i++) all.push("Holiday photo " + i + ".jpg")
    return all
  }

  function pick(extra) {
    return Object.assign({
      type: "pick", mode: "open", multiple: false, title: "", app: "", accept: "", folder: test.scratch, name: "", select: "",
      files: [], filters: [], filter: 0, choices: [], places: [], hidden: false
    }, extra)
  }

  // A folder whose path takes some 40 lines: where a save goes.
  readonly property string longFolder: {
    var parts = []
    for (var i = 0; i < 200; i++) parts.push("Folder number " + i)
    return test.scratch + "/" + parts.join("/")
  }

  readonly property var places: [
    { label: "Home", path: test.home, glyph: "home" },
    { label: "Pictures", path: test.home + "/scratch/Pictures", glyph: "pictures" }
  ]
  readonly property var filters: [
    { name: "Images", globs: ["*.png", "*.jpg"] },
    { name: "All files", globs: ["*"] }
  ]

  property var steps: []
  property int tries: 0

  // The longest the shell's thread went without a turn, from gapFrom on:
  // this timer's ticks come late by as much.
  property real gapFrom: 0
  property real gapLast: 0
  property real gapWorst: 0
  Timer {
    id: gapTimer
    interval: 20
    repeat: true
    onTriggered: {
      var now = Date.now()
      test.gapWorst = Math.max(test.gapWorst, now - test.gapLast)
      test.gapLast = now
    }
  }

  Timer {
    id: next
    interval: 50
    onTriggered: {
      if (test.steps.length === 0) {
        console.log("DONE")
        Qt.quit()
        return
      }
      if (test.steps[0]() === false && test.tries < 100) {
        test.tries++
      } else {
        if (test.tries >= 100) check(false, "a step that never came true (" + test.steps.length + " left)")
        test.tries = 0
        test.steps.shift()
      }
      next.restart()
    }
  }

  function ready() {
    var w = win()
    return !!w && w.count() > 0 && w.field !== undefined
  }

  Component.onCompleted: {
    // ---- the rules ----------------------------------------------------------
    var m = Model
    check(m.parse("not json") === null && m.parse('{"type":"later"}') === null && m.parse("[1]") === null
      && m.parse('{"type":"pick","mode":"nope","folder":"/x"}') === null && m.parse('{"type":"pick","mode":"open","folder":"x"}') === null,
      "a line that is not a pick is passed over")
    var r = m.parse(JSON.stringify({ type: "pick", mode: "save", folder: "/a/./b/", name: "x.png", filter: 9, hidden: true, multiple: true,
      choices: [{ id: "e", label: "Encoding", options: [{ id: "u", label: "UTF-8" }], value: "zz" }, { id: "b", label: "BOM", options: [], value: "yes" }, { id: 3 }],
      filters: [{ name: "A", globs: ["*.a", 4] }, 7], places: [{ label: "Bad", path: "rel" }, { label: "Root", path: "/" }] }))
    check(r.folder === "/a/b" && r.filter === 0 && r.hidden && !r.multiple && r.filters.length === 1 && r.filters[0].globs.length === 1,
      "a request is made tidy: its folder, the filter in range, no several in a save, only the globs that are strings")
    check(r.choices.length === 2 && r.choices[0].value === "u" && r.choices[1].value === "false" && r.places.length === 1,
      "a choice's value is one of its options, a switch's is true or false, a place has an absolute path")
    var many = []
    for (var i = 0; i < 100; i++) many.push({ name: "f" + i, globs: ["*"] })
    check(m.parse(JSON.stringify({ type: "pick", mode: "open", folder: "/", filters: many })).filters.length === 64, "at most 64 filters")
    check(m.title({ mode: "open", title: "" }) === "Open" && m.title({ mode: "folder", title: "" }) === "Choose a Folder" && m.title({ mode: "save-files", title: "" }) === "Save Files"
      && m.title({ mode: "save", title: "Export Image" }) === "Export Image", "a title: the app's, else the mode's")
    check(m.acceptWords({ mode: "folder", accept: "" }) === "Choose" && m.acceptWords({ mode: "open", accept: "Import" }) === "Import" && m.acceptWords({ mode: "save", accept: "" }) === "Save",
      "the accept button's words")
    check(m.join("/", "a") === "/a" && m.join("/x", "a b") === "/x/a b" && m.parent("/x/y") === "/x" && m.parent("/x") === "/" && m.parent("/") === "/" && m.baseName("/x/y.z") === "y.z",
      "paths joined and split")
    check(m.breadcrumbs("/a/b", "").map(function (c) { return c.label }).join() === "/,a,b" && m.breadcrumbs("/h/u/Pictures", "/h/u").map(function (c) { return c.label + c.path }).join() === "Home/h/u,Pictures/h/u/Pictures",
      "the trail of a path, from the root or from home")
    var long = m.collapse(m.breadcrumbs("/a/b/c/d/e/f", ""), 5, 3)
    check(long.map(function (c) { return c.label }).join() === "/,…,d,e,f" && long[1].path === "/a/b/c", "a long trail loses its middle, the ellipsis going to the last part it hides")
    check(m.fileUrl("/a/b#c/d?e/50%") === "file:///a/b%23c/d%3Fe/50%25" && m.fileUrl("/") === "file:///" && m.fileUrl("/x y") === "file:///x%20y", "an address, each part percent-encoded")
    check(m.nameProblem("") === "empty" && m.nameProblem("a/b") === "slash" && m.nameProblem(".") === "dots" && m.nameProblem("..") === "dots" && m.nameProblem("a.b") === "",
      "what a name may not be")
    check(m.overwriteQuestion("a.png", "/h/Pictures") === "“a.png” already exists in “Pictures”. Replace it?", "the question on replacing")
    var png = ["*.png"], jpg = ["*.jpg", "*.jpeg"]
    check(m.swapExtension("a.PNG", png, jpg) === "a.jpg" && m.swapExtension("a.txt", png, jpg) === "a.txt" && m.swapExtension("a.png", png, ["*"]) === "a.png"
      && m.swapExtension("a.png", png, ["image*"]) === "a.png" && m.swapExtension("noext", ["*"], jpg) === "noext" && m.swapExtension("a.tar.gz", ["*.gz"], png) === "a.tar.png",
      "the extension follows the filter, only from a matching one to a plain *.ext")
    check(m.stemLength("report.pdf") === 6 && m.stemLength(".bashrc") === 7 && m.stemLength("noext") === 5, "a stem")
    var rows = ["alpha", "Beta", "bravo", "charlie"]
    var at = function (i) { return rows[i] }
    check(m.typeAhead(4, at, "b", 0) === 1 && m.typeAhead(4, at, "b", 2) === 2 && m.typeAhead(4, at, "br", 0) === 2 && m.typeAhead(4, at, "z", 0) === -1 && m.typeAhead(4, at, "", 0) === -1,
      "type-ahead: the first name from where it is, ignoring case")
    var now = new Date(2026, 10, 20, 15, 30).getTime()
    check(m.dateLabel(new Date(2026, 10, 20, 14, 2).getTime(), now) === "Today 14:02" && m.dateLabel(new Date(2026, 10, 19, 9, 10).getTime(), now) === "Yesterday 09:10"
      && m.dateLabel(new Date(2026, 2, 12, 8, 0).getTime(), now) === "12 Mar" && m.dateLabel(new Date(2025, 2, 12, 8, 0).getTime(), now) === "12 Mar 2025",
      "dates: today, yesterday, this year, before")
    check(m.sizeLabel(0) === "0 B" && m.sizeLabel(812) === "812 B" && m.sizeLabel(4000) === "4 KB" && m.sizeLabel(1200000) === "1.2 MB" && m.sizeLabel(15400) === "15 KB" && m.sizeLabel(2500000000) === "2.5 GB",
      "sizes in thousands")
    check(m.isImage("PNG") && m.isImage("avif") && !m.isImage("txt") && !m.isImage(""), "the images that get a picture")
    check(m.kindOf("PDF") === "pdf" && m.kindOf("rs") === "code" && m.kindOf("zip") === "archive" && m.kindOf("xyz") === "file" && m.fileGlyph(true, "") === m.glyph("folder"), "a file's kind and glyph")
    check(m.savesLine(["a.txt", "b.txt"]) === "Saves 2 files: a.txt, b.txt" && m.savesLine(["a"]) === "Saves 1 file: a", "what save-files says")
    var saving = function (files) { return m.parse(JSON.stringify(pick({ mode: "save-files", folder: "/h", files: files }))) }
    var seventy = test.sixtyFour.concat([".vimrc", ".gitconfig", "x.txt"])
    check(saving(test.sixtyFour).files.length === 64 && saving(seventy) === null && saving(["a.txt", ".vimrc"]) === null
      && saving(["a.txt", "../b"]) === null && saving(["a.txt", ""]) === null && saving(["a\nb"]) === null && saving(["a.txt", 7]) === null,
      "save-files: up to 64 names, each a plain file's, or no pick (67 names with .vimrc, a dot-file, a path)")
    // R153: names are held to the table nova-sessiond holds them to.
    var hiding = ["a\u3164b", "a\ufe0eb", "a\u034fb", "a\udb40\udc41b", "a\ud834\udd73b", "a\u2028b", "a\u00a0b", "invoice\u202efdp.desktop"]
    var joined = ["\ud83d\udc69\u200d\ud83d\udcbb.txt", "\u2764\ufe0f.txt", "\u0645\u06cc\u200c\u062e\u0648\u0627\u0647\u0645.txt"]
    var taken = hiding.filter(function (n) { return saving([n]) !== null })
    var lost = joined.filter(function (n) { return saving([n]) === null })
    check(taken.length === 0 && lost.length === 0,
      "a name with a character shown as nothing, a line break or another space is none; emoji's and Persian's joiners stay"
      + (taken.length + lost.length > 0 ? " (taken: " + JSON.stringify(taken) + ", lost: " + JSON.stringify(lost) + ")" : ""))
    check(["Invoice.pdf" + " ".repeat(200) + ".desktop", " lead.txt", "trail.txt ", "dots.", "CON", "con.txt", "Lpt9.tar.gz", "\u00e9".repeat(128)].every(function (n) { return saving([n]) === null })
      && saving(["Invoice  2.pdf", "CONTRACT.pdf", "com10.txt", "\u00e9".repeat(127)]).files.length === 4,
      "so is one whose end a run of spaces pushes out of sight, one Windows and FAT refuse, one past 255 bytes (R153)")
    var nits = ["Invoice.pdf" + "\u2800".repeat(78) + ".desktop", "\u2800lead.txt", "a\u06001.txt", "a\ufff9b\ufffb.txt", "a\ud80d\udc30b", "a\ud804\udcbd1",
      "con .txt", "COM\u00b9", "lpt\u00b3.log", "CONIN$", "conout$.txt", "COM0"]
    var nitsTaken = nits.filter(function (n) { return saving([n]) !== null })
    var nitsKept = saving(["a\u2800\u2800b.txt", "CONINX.txt", "COM\u00b90.txt"])
    check(nitsTaken.length === 0 && nitsKept !== null && nitsKept.files.length === 3,
      "and one with Braille's blank as a run of spaces, a format mark, or a name Windows keeps for a device (recheck165): taken "
      + JSON.stringify(nitsTaken) + ", kept " + (nitsKept ? nitsKept.files.length : "none"))
    // recheck165: the question before an answer through a link into a
    // hidden folder names the one link, and where it leads as the granted
    // paths say, each as one plain line; more than one such link is refused.
    var linkCheck = typeof m.linkCheck === "function" ? m.linkCheck : function () { return {} }
    var throughOne = linkCheck(["/h/Notes/todo.md", "/h/Notes/b.md", "/h/c.md"],
      { home: "/h", paths: { "/h/Notes/todo.md": "/h/.b/todo.md", "/h/Notes/b.md": "/h/.b/b.md", "/h/c.md": "/h/c.md" }, links: ["/h/Notes"] }, "/h", "open")
    check(throughOne.question === "“Notes” is a link to ~/.b. Open it?" && throughOne.yes === "Open"
      && String(throughOne.paths) === "/h/.b/todo.md,/h/.b/b.md,/h/c.md",
      "the link question names where the link leads as the paths granted say: " + JSON.stringify(throughOne))
    var throughTwo = linkCheck(["/h/Notes/todo.md", "/h/Keys/id"],
      { home: "/h", paths: { "/h/Notes/todo.md": "/h/.b/todo.md", "/h/Keys/id": "/h/.ssh/id" }, links: ["/h/Notes", "/h/Keys"] }, "/h", "open")
    check(typeof throughTwo.refused === "string" && throughTwo.question === undefined && throughTwo.answer === undefined,
      "an answer through two links into hidden folders is refused, not granted on one yes: " + JSON.stringify(throughTwo))
    var lost = linkCheck(["/h/x/f"], { home: "/h", paths: { "/h/x/f": "/h/.b/g" }, links: ["/h/x"] }, "/h", "save")
    check(typeof lost.refused === "string", "as is one whose link no longer leads where its path does: " + JSON.stringify(lost))
    var crooked = linkCheck(["/h/L"], { home: "/h", paths: { "/h/L": "/h/.b/" + "y\n".repeat(150) }, links: ["/h/L"] }, "/h", "save")
    var plainQuestion = typeof crooked.question === "string" && !/[\n\u2028]/.test(crooked.question)
    check(plainQuestion && crooked.question.length < 160 && crooked.question.indexOf("…") > 0,
      "the link and where it leads are each one plain line, capped: " + JSON.stringify(crooked.question))
    // recheck165-F2: a folder through a link to home, or to /, is asked
    // about, as nova-sessiond refuses it: a folder pick would grant all.
    var toHome = linkCheck(["/h/Downloads/Photos"], { home: "/h", paths: { "/h/Downloads/Photos": "/h" }, links: ["/h/Downloads/Photos"] }, "/h", "folder")
    var toRoot = linkCheck(["/h/Downloads/Photos"], { home: "/h", paths: { "/h/Downloads/Photos": "/" }, links: ["/h/Downloads/Photos"] }, "/h", "folder")
    var notAbove = linkCheck(["/h/Downloads/Photos"], { home: "/h", paths: { "/h/Downloads/Photos": "/h/Pictures" }, links: ["/h/Downloads/Photos"] }, "/h", "folder")
    check(toHome.question === "“Photos” is a link to ~. Choose it?" && String(toHome.paths) === "/h"
      && toRoot.question === "“Photos” is a link to /. Choose it?" && String(toRoot.paths) === "/"
      && String(linkCheck(["/h"], { home: "/h", paths: { "/h": "/h" }, links: [] }, "/h", "folder").answer) === "/h",
      "a folder through a link to home or to / is asked about; home itself is not: "
      + JSON.stringify([toHome, toRoot]))
    // recheck181-R5: any link out of the folder it is in is asked about,
    // naming where it leads (~/Downloads/Exports to ~/Documents); a link
    // to a folder beside it is not. REAL_PATHS says each link's folder and
    // where it leads.
    var leads = function (link, folder, to) { var l = {}; l[link] = { folder: folder, to: to }; return l }
    var exports = linkCheck(["/h/Downloads/Exports"], { home: "/h", paths: { "/h/Downloads/Exports": "/h/Documents" }, links: ["/h/Downloads/Exports"],
      leads: leads("/h/Downloads/Exports", "/h/Downloads", "/h/Documents") }, "/h", "folder")
    var latest = linkCheck(["/h/Downloads/latest/f.pdf"], { home: "/h", paths: { "/h/Downloads/latest/f.pdf": "/h/Downloads/2026/f.pdf" }, links: ["/h/Downloads/latest"],
      leads: leads("/h/Downloads/latest", "/h/Downloads", "/h/Downloads/2026") }, "/h", "open")
    check(exports.question === "“Exports” is a link to ~/Documents. Choose it?" && String(exports.paths) === "/h/Documents"
      && notAbove.question === "“Photos” is a link to ~/Pictures. Choose it?" && String(latest.answer) === "/h/Downloads/latest/f.pdf",
      "a link out of its folder is asked about, one within it is not: " + JSON.stringify([exports, notAbove, latest]))
    // A link that is one of the sidebar's places (~/Downloads itself a link
    // to another drive) is the user's, and is not asked about.
    var relocated = function (places) {
      return linkCheck(["/h/Downloads/a.pdf"], { home: "/h", paths: { "/h/Downloads/a.pdf": "/d/Downloads/a.pdf" }, links: ["/h/Downloads"],
        leads: leads("/h/Downloads", "/h", "/d/Downloads") }, "/h", "open", places)
    }
    check(String(relocated(["/h", "/h/Downloads"]).answer) === "/h/Downloads/a.pdf"
      && relocated(["/h"]).question === "“Downloads” is a link to /d/Downloads. Open it?",
      "a link that is a place of the sidebar's is not asked about, the same link that is none is: "
      + JSON.stringify([relocated(["/h", "/h/Downloads"]), relocated(["/h"])]))
    var said = typeof m.realPaths === "function"
      ? m.realPaths("/h\0/h/Documents/a\0links\0/h/Downloads/Exports\0/h/Downloads\0/h/Documents\0", ["/h/Downloads/Exports/a"]) : null
    check(!!said && said.paths["/h/Downloads/Exports/a"] === "/h/Documents/a" && String(said.links) === "/h/Downloads/Exports"
      && !!said.leads && JSON.stringify(said.leads["/h/Downloads/Exports"]) === JSON.stringify({ folder: "/h/Downloads", to: "/h/Documents" }),
      "what REAL_PATHS says is read with each link's folder and where it leads: " + JSON.stringify(said))
    // recheck181: a hidden folder is known by its place, not its name:
    // ~/Downloads/.ssh, a link to ~/.ssh, is asked about, and so is a save
    // into ~/.config/autostart through ~/Downloads/.config; ~/.ssh shown
    // as it is is not.
    var sshFolder = linkCheck(["/h/Downloads/.ssh"], { home: "/h", paths: { "/h/Downloads/.ssh": "/h/.ssh" }, links: ["/h/Downloads/.ssh"] }, "/h", "folder")
    var sshKey = linkCheck(["/h/Downloads/.ssh/id_ed25519"], { home: "/h", paths: { "/h/Downloads/.ssh/id_ed25519": "/h/.ssh/id_ed25519" }, links: ["/h/Downloads/.ssh"] }, "/h", "open")
    var autostart = linkCheck(["/h/Downloads/.config/autostart/x.desktop"],
      { home: "/h", paths: { "/h/Downloads/.config/autostart/x.desktop": "/h/.config/autostart/x.desktop" }, links: ["/h/Downloads/.config"] }, "/h", "save")
    var ownKey = linkCheck(["/h/.ssh/id_ed25519"], { home: "/h", paths: { "/h/.ssh/id_ed25519": "/h/.ssh/id_ed25519" }, links: [] }, "/h", "open")
    check(sshFolder.question === "“.ssh” is a link to ~/.ssh. Choose it?" && sshKey.question === "“.ssh” is a link to ~/.ssh. Open it?"
      && autostart.question === "“.config” is a link to ~/.config. Save there?" && String(ownKey.answer) === "/h/.ssh/id_ed25519",
      "a hidden folder is known by its place, not its name: " + JSON.stringify([sshFolder, sshKey, autostart, ownKey]))
    var oneLine = typeof m.oneLine === "function" ? m.oneLine : function (s) { return s }
    check(oneLine("Look\n\n here\u200b\u2028now ", 48) === "Look here now" && oneLine("x".repeat(100), 48) === "x".repeat(24) + "…" + "x".repeat(23)
      && oneLine("\ud83d\ude00".repeat(60), 48).length === 47 * 2 + 1,
      "a name an app made is one plain line of at most 48 characters, a pair of halves one")

    // R153: a glob costly to match is passed over, and a glob is matched in
    // one walk along the name, whatever its wildcards.
    var costly = m.parse(JSON.stringify(pick({ filters: [{ name: "Costly", globs: ["*?".repeat(20) + ".0", "*?*?.x", "*." + "x".repeat(31), "*.tar.gz", "a?b*c?", "*." + "x".repeat(30),
      "*a*a*abbb", "*a*abbb", "a*b*", "*.so.[0-9]*", "README*", "*"] }] })))
    check(costly.filters[0].globs.join() === "*.tar.gz,a?b*c?,*." + "x".repeat(30) + ",a*b*,*.so.[0-9]*,README*,*",
      "a glob of more than 3 wildcards, more than one * before its last character, or longer than 32 characters is passed over: "
      + costly.filters[0].globs.join(" "))
    // recheck193: a filter keeps its first 8 globs that the list cannot look
    // up, and every one it can, as nova-sessiond does with the same globs
    // (filechooser.rs's a_filter_keeps_few_globs_it_cannot_look_up).
    var slowGiven = [], slowKept = []
    for (var k = 0; k < 12; k++) {
      slowGiven.push("*.k" + k, "a*" + k + "b*")
      slowKept.push("*.k" + k)
      if (k < 8) slowKept.push("a*" + k + "b*")
    }
    var lookups = ["*", "Makefile", "*.png", "IMG*"], slows = ["a?c", "*.?pg", "a*b", "a*b*", "*.so.[0-9]*", "**"]
    var slowFilter = m.parse(JSON.stringify(pick({ filters: [{ name: "Slow", globs: slowGiven }] }))).filters[0]
    check(typeof m.lookedUp === "function" && lookups.every(function (g) { return m.lookedUp(g) }) && !slows.some(function (g) { return m.lookedUp(g) })
      && slowFilter.globs.join() === slowKept.join(),
      "a filter keeps its first 8 globs that cannot be looked up, and every one that can: " + slowFilter.globs.join(" "))
    // R153: the same caps as nova-sessiond's: 512 globs a filter, 4096 in
    // all, the filters past them not shown.
    var globList = function (n, tag) { var g = []; for (var i = 0; i < n; i++) g.push("*." + tag + i); return g }
    var wide = []
    for (var w = 0; w < 9; w++) wide.push({ name: "W" + w, globs: globList(600, "w" + w + "x") })
    var capped = m.parse(JSON.stringify(pick({ filters: wide })))
    check(capped.filters.length === 8 && capped.filters.every(function (f) { return f.globs.length === 512 }) && capped.filters[0].globs[0] === "*.w0x0",
      "a filter's first 512 globs are kept, and the filters past 4096 in all are not shown: " + capped.filters.length)
    var started = Date.now()
    var matched = m.globMatches("*?".repeat(6) + ".", "Quarterly report for the board 2026.pdf")
    var took = Date.now() - started
    check(!matched && took < 50 && m.globMatches("*.TXT", "a.txt") && m.globMatches("a?c", "abc") && m.globMatches("*a*b", "xaxb")
      && !m.globMatches("*a*b", "xaxbx") && m.globMatches("*", "") && !m.globMatches("?", "") && m.globMatches("we#ird?%.txt", "we#ird!%.TXT"),
      "a glob is matched in one walk along the name (" + took + " ms)")
    // recheck181: the list's own test of a name against a filter's globs,
    // a lookup for the usual ones, says what that walk says; and a line of
    // the folder's reading is a row.
    var globCases = ["*.png", "*.PNG", "Makefile", "img*", "a?c", "*a*b", "a*b*", "*?", "?*", "a*", "*", "*.tar.gz", "we#ird?%.txt", "*x?y*", "*a*a*ab"]
    var nameCases = ["photo.png", "PHOTO.PNG", "makefile", "IMG_0001.jpg", "abc", "xaxb", "xaxbx", "", "a", "archive.tar.gz", "we#ird!%.TXT", "zzxQyzz", "ab", "aaab"]
    var agree = typeof m.globTest === "function"
    if (agree) globCases.forEach(function (g) { nameCases.forEach(function (n) { if (m.globTest([g])(n) !== m.globMatches(g, n)) agree = false }) })
    check(agree && m.globTest([])("x") && !m.globTest(["*.png", "*.jpg"])("a.gif") && m.globTest(["*.png", "*.jpg"])("A.JPG"),
      "the list's test of a name against globs says what one walk along it says")
    var row = typeof m.entry === "function" ? m.entry("1/1/6/1796496803.5/notes.tar.gz", "/h") : null
    check(!!row && row.filePath === "/h/notes.tar.gz" && !row.fileIsDir && row.fileIsLink && row.fileSize === 6 && row.fileModified === 1796496803500
      && row.fileSuffix === "gz" && m.entry("x", "/h") === null && m.entry("0/0/4096/1.0/docs", "/").fileIsDir,
      "a line of a folder's reading is a row: " + JSON.stringify(row))
    // R130-A: by the letters, this is ~/.config/autostart; to the system,
    // through the link, a folder of the app's own.
    var trick = "/run/user/1000/app/com.evil/L/../../../../../../home/andre/.config/autostart"
    check(m.parse(JSON.stringify(pick({ mode: "save", folder: trick, name: "Invoice.desktop" }))) === null,
      "a folder with .. in it is no pick: the window would resolve it by the letters, the system through a link")
    var dotted = m.parse(JSON.stringify(pick({ mode: "save", folder: "/h", select: "/h/x/../.config/a", places: [{ label: "Up", path: "/h/../etc" }, { label: "Home", path: "/h" }] })))
    check(dotted.select === "" && dotted.places.length === 1 && dotted.places[0].path === "/h", "nor is a path to select, or a place, with .. in it")
    var dot = m.parse(JSON.stringify(pick({ mode: "save", folder: "/h", name: ".gitconfig", select: "/h/.gitconfig" })))
    check(dot.name === "" && dot.select === "", "a save's dot-file name is none, and the dot-file not chosen (R130-C)")
    var turned = ["invoice\u202efdp.desktop", "a\u200bb.txt", "\u2066x", "\ufeffy", "line\u2028break"]
    check(turned.every(function (n) { return saving(["a.txt", n]) === null && m.parse(JSON.stringify(pick({ mode: "save", name: n }))).name === "" }),
      "a name with a mark that turns or hides text is refused in save-files, and none in a save (R130-E)")
    check(saving(["\u0646\u0627\u0645\u0647\u200c\u0647\u0627.txt", "\ud83d\udc69\u200d\ud83d\udcbb notes.txt"]).files.length === 2
      && m.parse(JSON.stringify(pick({ mode: "save", name: "Invoice.pdf" }))).name === "Invoice.pdf",
      "Persian's and emoji's joiners turn nothing")
    check(m.placeFor([{ path: "/h" }, { path: "/h/Docs" }, { path: "/" }], "/h/Docs/x") === 1 && m.placeFor([{ path: "/h" }], "/hh") === -1, "the place holding a folder: the longest")
    check(m.resolveLocation("~", "/h", "/f") === "/h" && m.resolveLocation("~/x", "/h", "/f") === "/h/x" && m.resolveLocation("y", "/h", "/f") === "/f/y" && m.resolveLocation("/a/../b", "/h", "/f") === "/b",
      "a typed location")
    check(m.freeName("New Folder", function (n) { return n === "New Folder" || n === "New Folder 2" }) === "New Folder 3", "a name not taken")
    check(m.answerLine(["/a"], -1, { x: "1" }, false) === '{"type":"answer","paths":["/a"],"filter":-1,"choices":{"x":"1"},"hidden":false}\n' && m.cancelLine() === '{"type":"cancel"}\n', "the lines the window says")

    // ---- the picks ----------------------------------------------------------
    steps = [
      function () { return test.made && picker.window === null },
      function () {
        check(!picker.window, "no window while nobody asks")
        appA.connected = true
      },
      function () { return appA.connected },
      // ---- open, several, with filters ----
      function () {
        say(appA, pick({ multiple: true, app: "Editor", filters: filters, filter: 1, select: test.scratch + "/a.txt", places: places }))
      },
      function () { return ready() },
      function () {
        var w = win()
        check(w.title === "Open" && w.visible, "a window titled for its mode")
        check(names() === "docs,empty,locked,Pictures,a.txt,b.txt,notes.md,Photo.PNG,report.pdf,we#ird?%.txt", "folders first, then files, hidden ones left out: " + names())
        check(w.chosenPaths.join() === test.scratch + "/a.txt", "the file asked to select is selected")
        check(w.placeIndex === 0 && w.field === "", "the place that holds the folder is lit; the keys are in the list")
        key(Qt.Key_Down)
        check(w.chosenPaths.join() === test.scratch + "/b.txt", "Down moves the selection")
        key(Qt.Key_End)
        check(w.chosenPaths.join() === test.scratch + "/we#ird?%.txt", "End goes to the last row")
        key(Qt.Key_Home)
        check(w.chosenPaths.join() === test.scratch + "/docs", "Home to the first")
        w.choose(rowOf("a.txt"), Qt.NoModifier)
        w.choose(rowOf("notes.md"), Qt.ShiftModifier)
        check(w.chosenFiles.length === 3, "Shift extends the selection to a range")
        w.choose(rowOf("b.txt"), Qt.ControlModifier)
        check(w.chosenFiles.length === 2 && w.chosenFiles.indexOf(test.scratch + "/b.txt") < 0, "Control takes one away")
        key(Qt.Key_A, "a", Qt.ControlModifier)
        check(w.chosenFiles.length === 6 && w.chosenDirs.length === 0, "Control+A chooses every file")
        w.chooseFilter(0)
      },
      function () { return names() === "docs,empty,locked,Pictures,Photo.PNG" },
      function () {
        check(true, "a filter keeps the folders and the files that match, whatever their case")
        check(win().chosenPaths.length === 0 && win().filterIndex === 0, "and clears the selection")
        // Two changes to the list in one go: the picker's list for each
        // filter is what keeps Qt from losing the second (Picker.qml).
        key(Qt.Key_H, "h", Qt.ControlModifier)
        win().chooseFilter(1)
      },
      function () { return rowOf(".hidden.txt") >= 0 },
      function () {
        check(win().hidden, "Control+H shows hidden files")
        win().choose(rowOf("we#ird?%.txt"), Qt.NoModifier)
        win().choose(rowOf("a.txt"), Qt.ControlModifier)
        key(Qt.Key_Return)
      },
      function () { return heardA.length === 1 },
      function () {
        check(heardA[0] === JSON.stringify({ type: "answer", paths: [test.scratch + "/we#ird?%.txt", test.scratch + "/a.txt"], filter: 1, choices: {}, hidden: true }),
          "Return answers with the files chosen, the filter and the hidden state: " + heardA[0])
      },
      function () { return !appA.connected && picker.window === null },
      function () {
        check(true, "then the connection closes, and the window is gone")
        appA.connected = true
      },
      function () { return appA.connected },
      // ---- open: folders, history, keys ----
      function () { say(appA, pick({ places: places, filters: filters, filter: 1 })) },
      function () { return ready() },
      function () {
        var w = win()
        w.choose(rowOf("docs"), Qt.NoModifier)
        check(w.chosenDirs.length === 1 && w.canAccept, "a folder can be chosen in a list of files")
        key(Qt.Key_Return)
      },
      function () { return win().folder === test.scratch + "/docs" && rowOf("inner.txt") >= 0 },
      function () {
        var w = win()
        check(w.chosenPaths.length === 0 && w.canBack && !w.canForward, "Return enters a folder; the selection is cleared")
        key(Qt.Key_Left, "", Qt.AltModifier)
      },
      function () { return win().folder === test.scratch && rowOf("docs") >= 0 },
      function () {
        key(Qt.Key_Right, "", Qt.AltModifier)
      },
      function () { return win().folder === test.scratch + "/docs" },
      function () {
        key(Qt.Key_Backspace)
      },
      function () { return win().folder === test.scratch && rowOf("docs") >= 0 },
      function () {
        check(true, "Alt+Left and Alt+Right go back and forward; Backspace goes to the parent")
        key(Qt.Key_P, "p")
        check(win().chosenPaths.join() === test.scratch + "/Pictures", "typing letters jumps to the first name that begins with them")
        key(Qt.Key_Up, "", Qt.AltModifier)
      },
      function () { return win().folder === test.home },
      function () {
        var w = win()
        check(w.placeIndex === 0, "Alt+Up goes up, and the place that holds the folder is lit")
        w.navigate(test.scratch + "/Pictures")
        check(w.placeIndex === 1, "the longest place wins")
        w.navigate(test.scratch)
        check(key(Qt.Key_Slash, "/") && w.locating && w.locationInput.text === "/" && w.field === "location", "typing / opens the location field")
        check(key(Qt.Key_Escape) && !w.locating && !w.done, "Escape closes it, and does not cancel")
        key(Qt.Key_L, "l", Qt.ControlModifier)
        check(w.locating && w.locationInput.text === test.scratch, "Control+L opens it on the folder")
        w.locationInput.text = "~/scratch/docs"
        w.goToLocation()
      },
      function () { return win().folder === test.scratch + "/docs" },
      function () {
        check(!win().locating, "a folder typed with ~ is entered")
        key(Qt.Key_L, "l", Qt.ControlModifier)
        win().locationInput.text = test.scratch + "/a.txt"
        win().goToLocation()
      },
      function () { return heardA.length === 2 },
      function () {
        check(heardA[1] === JSON.stringify({ type: "answer", paths: [test.scratch + "/a.txt"], filter: 1, choices: {}, hidden: false }), "in open, a file typed in the location field answers: " + heardA[1])
        appA.connected = true
      },
      function () { return appA.connected && !picker.window },
      // ---- save ----
      function () {
        say(appA, pick({ mode: "save", name: "report.pdf", filters: [{ name: "PDF", globs: ["*.pdf"] }, { name: "Text", globs: ["*.txt"] }, { name: "All files", globs: ["*"] }],
          app: "Writer", title: "Export", accept: "Export", filter: 0, hidden: false, places: places,
          choices: [{ id: "encoding", label: "Encoding", options: [{ id: "utf8", label: "UTF-8" }, { id: "latin1", label: "Western" }], value: "utf8" }, { id: "bom", label: "Write a byte order mark", options: [], value: "false" }] }))
      },
      function () { return ready() && win().nameInput.text === "report.pdf" },
      function () {
        var w = win()
        check(w.title === "Export" && w.saves && w.canAccept, "a save window, titled by the app")
        check(w.savesWhere.visible && w.savesWhere.text === "Saves in " + test.scratch, "it says the whole path of where it saves: " + w.savesWhere.text)
        check(w.nameInput.selectionStart === 0 && w.nameInput.selectionEnd === 6 && w.field === "name", "the name has the keys, its stem chosen, not its extension")
        check(names() === "docs,empty,locked,Pictures,report.pdf", "the filter's files: " + names())
        w.chooseFilter(1)
        check(w.nameInput.text === "report.txt", "the name's extension follows the filter")
        w.chooseFilter(2)
        check(w.nameInput.text === "report.txt", "and stays when the filter has no plain extension")
        w.chooseFilter(0)
        check(w.nameInput.text === "report.pdf", "and goes back")
        w.chooseFilter(2)
      },
      // Four filters in a row: the list is the last one's.
      function () { return rowOf("a.txt") >= 0 && rowOf("report.pdf") >= 0 },
      function () {
        var w = win()
        w.nameInput.text = "a/b"
        w.accept()
        check(w.message === "A name can’t contain “/”." && !w.done, "a name with a slash is refused, in words")
        w.nameInput.text = ".."
        w.accept()
        check(w.message.indexOf("..") >= 0 && !w.done, "so is ..")
        w.nameInput.text = ""
        check(!w.canAccept, "an empty name leaves nothing to accept")
        w.choose(rowOf("b.txt"), Qt.NoModifier)
        check(w.nameInput.text === "b.txt", "clicking a file puts its name in the field")
        w.nameInput.text = "docs"
        w.accept()
      },
      function () { return win().folder === test.scratch + "/docs" },
      function () {
        check(win().nameInput.text === "", "a name that is a folder enters it")
        win().goBack()
        win().nameInput.text = "a.txt"
        win().accept()
      },
      function () { return win().confirm.asking },
      function () {
        check(win().confirm.question === "“a.txt” already exists in “scratch”. Replace it?" && win().confirm.yes === "Replace", "a file of that name asks, in the window")
        key(Qt.Key_Escape)
        check(!win().confirm.asking && !win().done, "Escape keeps it")
        win().accept()
      },
      function () { return win().confirm.asking },
      function () {
        win().setChoice("bom", "true")
        win().setChoice("encoding", "latin1")
        key(Qt.Key_Return)
      },
      function () { return heardA.length === 3 },
      function () {
        check(heardA[2] === JSON.stringify({ type: "answer", paths: [test.scratch + "/a.txt"], filter: 2, choices: { encoding: "latin1", bom: "true" }, hidden: false }),
          "Replace answers, with the choices: " + heardA[2])
        appA.connected = true
      },
      function () { return appA.connected && !picker.window },
      // ---- save: a new folder, a name that is free ----
      function () { say(appA, pick({ mode: "save", name: "", places: places })) },
      function () { return ready() },
      function () {
        var w = win()
        check(w.field === "name" && !w.canAccept, "an empty name has the keys, and nothing to accept")
        w.startNaming()
        check(w.naming && w.newInput.text === "New Folder", "New Folder proposes its name")
        w.newInput.text = "a/b"
        w.makeFolder()
        check(w.message.indexOf("/") >= 0, "a folder name with a slash is refused")
        w.newInput.text = "docs"
        w.makeFolder()
      },
      function () { return win().message.indexOf("already exists") >= 0 },
      function () {
        check(win().message === "“docs” already exists.", "a folder that exists is said so in plain words")
        win().newInput.text = "New Folder"
        win().makeFolder()
      },
      function () { return win().folder === test.scratch + "/New Folder" },
      function () {
        check(!win().naming, "a folder made is entered")
        win().goUp()
      },
      function () { return win().folder === test.scratch && rowOf("New Folder") >= 0 },
      function () {
        win().startNaming()
        check(win().newInput.text === "New Folder 2", "and the next is numbered")
        key(Qt.Key_Escape)
        check(!win().naming && !win().done, "Escape leaves the name without cancelling")
        win().nameInput.text = "x.txt"
        win().navigate(test.scratch + "/empty")
      },
      function () { return win().bareKind === "empty" },
      function () {
        check(true, "an empty folder is known to be empty")
        win().navigate(test.scratch + "/locked")
      },
      function () { return win().bareKind === "no" },
      function () {
        check(true, "a folder that can't be read is known so")
        key(Qt.Key_Escape)
      },
      function () { return heardA.length === 4 },
      function () {
        check(heardA[3] === '{"type":"cancel"}', "Escape cancels: the backend is told")
        appA.connected = true
      },
      function () { return appA.connected && !picker.window },
      // ---- folder ----
      function () { say(appA, pick({ mode: "folder", multiple: true, title: "Choose backup folders", places: places })) },
      function () { return ready() },
      function () {
        var w = win()
        check(w.title === "Choose backup folders" && w.picksFolders && w.canAccept, "a folder window with its app's title")
        w.choose(rowOf("a.txt"), Qt.NoModifier)
        check(w.chosenPaths.length === 0, "a file can't be chosen, though it is shown")
        key(Qt.Key_Down)
        check(w.chosenPaths.join() === test.scratch + "/docs", "the arrows pass over files")
        w.choose(rowOf("empty"), Qt.ControlModifier)
        key(Qt.Key_Return)
      },
      function () { return win().folder === test.scratch + "/empty" },
      function () {
        check(true, "Return enters the folder under the keys")
        win().accept()
      },
      function () { return heardA.length === 5 },
      function () {
        check(heardA[4] === JSON.stringify({ type: "answer", paths: [test.scratch + "/empty"], filter: -1, choices: {}, hidden: false }), "with none chosen, the folder shown is the answer: " + heardA[4])
        appA.connected = true
      },
      function () { return appA.connected && !picker.window },
      // ---- save-files ----
      function () { say(appA, pick({ mode: "save-files", files: test.sixtyFour, places: places })) },
      function () { return ready() },
      function () {
        var w = win()
        check(w.title === "Save Files" && w.request.files.length === 64, "a save-files window")
        var list = w.savesList
        check(test.sixtyFour.every(function (n) { return list.text.indexOf(n) >= 0 }) && !list.truncated && list.lineCount > 1,
          "it lists every name it saves, none cut off")
        w.choose(rowOf("docs"), Qt.NoModifier)
        check(w.savesWhere.text === "Saves in " + test.scratch + "/docs", "and where: the folder chosen, in full")
        w.accept()
      },
      function () { return heardA.length === 6 },
      function () {
        check(heardA[5] === JSON.stringify({ type: "answer", paths: [test.scratch + "/docs"], filter: -1, choices: {}, hidden: false }), "the folder chosen is the answer: " + heardA[5])
        appA.connected = true
      },
      function () { return appA.connected && !picker.window },
      // ---- sorting, and the window closed by the manager ----
      function () { say(appA, pick({ filters: [] })) },
      function () { return ready() && !win().loading() },
      function () {
        var w = win()
        test.before = names()
        w.sortBy(2)
        check(w.sortField === 2 && !w.sortReversed, "a column sorts")
        w.sortBy(1)
        w.sortBy(1)
      },
      function () { return !win().loading() && win().count() > 0 },
      function () {
        var w = win(), dirs = [], files = []
        test.before.split(",").forEach(function (n, i) { (w.isDirAt(rowOf(n)) ? dirs : files).push(n) })
        var reversed = dirs.reverse().concat(files.reverse()).join(",")
        check(w.sortReversed && w.isDirAt(0) && names() === reversed,
          "the same column again reverses, and folders stay first: " + names())
        w.visible = false
      },
      function () { return heardA.length === 7 },
      function () {
        check(heardA[6] === '{"type":"cancel"}', "the window closed by the window manager cancels")
        appA.connected = true
      },
      function () { return appA.connected && !picker.window },
      // ---- the queue ----
      function () {
        appB.connected = true
        say(appA, pick({ title: "First" }))
      },
      function () { return appB.connected && ready() },
      function () {
        say(appB, pick({ title: "Second", mode: "folder" }))
      },
      function () { return picker.picks.length === 2 },
      function () {
        check(win().title === "First", "a second pick waits for the first")
        appB.connected = false
      },
      function () { return picker.picks.length === 1 },
      function () {
        check(win().title === "First", "and is dropped when it closes")
        appB.connected = true
      },
      function () { return appB.connected },
      function () { say(appB, pick({ title: "Third", mode: "save" })) },
      function () { return picker.picks.length === 2 },
      function () {
        win().cancel()
      },
      function () { return heardA.length === 8 && picker.window && picker.window.title === "Third" && picker.window.count() > 0 },
      function () {
        check(heardA[7] === '{"type":"cancel"}' && !appA.connected, "when the first ends, the next is shown, in a window of its own")
        appB.connected = false
      },
      function () { return !picker.window && picker.picks.length === 0 },
      function () {
        check(heardB.length === 0, "a backend that closes ends the window, and nothing is sent")
        appA.connected = true
      },
      // ---- what is not a pick ----
      function () { return appA.connected },
      function () { say(appA, "this is not json") },
      function () { return !appA.connected },
      function () {
        check(!picker.window && picker.picks.length === 0, "a line that is not a pick closes the connection, and shows nothing")
        appA.connected = true
      },
      function () { return appA.connected },
      function () { say(appA, pick({ folder: "relative" })) },
      function () { return !appA.connected },
      function () {
        check(!picker.window, "so does a folder that is not absolute")
        appA.connected = true
      },
      function () { return appA.connected },
      // ---- an app's words, capped, as nova-sessiond caps them ----
      function () {
        test.sentAt = Date.now()
        say(appA, pick({ title: "T".repeat(32 << 20), accept: "A".repeat(1000), filters: [{ name: "N".repeat(1000), globs: ["*.txt", "G".repeat(1000)] }],
          choices: [{ id: "I".repeat(1000), label: "Lost", options: [], value: "true" }, { id: "kept", label: "L".repeat(1000), options: [{ id: "O".repeat(1000), label: "x" }, { id: "b", label: "B".repeat(1000) }], value: "b" }] }))
      },
      function () { return ready() },
      function () {
        var w = win(), took = Date.now() - test.sentAt
        var short = function (t) { return t.length === 256 && t.slice(-1) === "…" }
        check(short(w.title) && short(w.request.accept) && short(w.filters[0].name) && w.filters[0].globs.join() === "*.txt",
          "an app's words are capped: the title, the button's, a filter's name; a glob too long is passed over")
        check(w.choices.length === 1 && short(w.choices[0].label) && w.choices[0].options.length === 1 && short(w.choices[0].options[0].label),
          "and a choice's words; a choice or an option whose id is too long to give back is passed over")
        check(took < 3000, "a 32 MiB title does not hold the shell up (" + took + " ms)")
        w.cancel()
      },
      function () { return !picker.window && !appA.connected },
      // ---- a long path to save in ----
      function () { appA.connected = true },
      function () { return appA.connected },
      function () { say(appA, pick({ mode: "save", name: "x.txt", folder: test.longFolder, places: places })) },
      function () { return !!win() && win().savesWhere.lineCount > 0 && win().height > 0 },
      function () {
        var w = win(), line = w.savesWhere, box = w.savesWhereBox, list = w.fileList
        var lineHeight = line.height / line.lineCount
        check(line.text === "Saves in " + test.longFolder && line.lineCount > 3, "a long path to save in is said whole (" + line.lineCount + " lines)")
        check(!!box && box.height <= 3 * lineHeight + 1 && !!list && list.height >= 3 * w.rowHeight,
          "in three lines, which scroll, and the list keeps its room (" + (box ? box.height : "no box") + " px, the list " + (list ? list.height : "none") + " px)")
        check(!!box && box.contentY > 0 && box.contentY + box.height >= box.contentHeight - 1,
          "showing the path's end, the folder it goes in (R153: " + (box ? box.contentY + " of " + box.contentHeight : "no box") + ")")
        w.cancel()
      },
      function () { return !picker.window && !appA.connected },
      // ---- a costly glob, the window closed as its list reads ----
      function () { appA.connected = true },
      function () { return appA.connected },
      function () {
        say(appA, pick({ folder: test.home + "/many", filters: [{ name: "Reports", globs: ["*?".repeat(20) + ".0", "*.pdf"] }] }))
      },
      function () { return !!win() },
      function () {
        test.gapStart()
        win().cancel()
      },
      function () { return !picker.window && Date.now() - test.gapFrom > 1000 },
      function () {
        gapTimer.running = false
        check(test.gapWorst < 200, "the window closed as its list reads 1,000 files leaves the shell no gap over 200 ms (" + test.gapWorst + " ms, R153)")
      },
      function () { return !appA.connected },
      // ---- recheck165: 512 globs within 3 wildcards, on 4 names made for them ----
      function () { appA.connected = true },
      function () { return appA.connected },
      function () {
        var letters = "bcdefghijk", globs = []
        for (var x = 0; x < 10; x++) for (var y = 0; y < 10; y++) for (var z = 0; z < 10; z++)
          if (globs.length < 512) globs.push("*a*a*a" + letters[x] + letters[y] + letters[z])
        say(appA, pick({ folder: test.home + "/crafted", filters: [{ name: "Crafted", globs: globs }] }))
      },
      function () { return !!win() },
      function () {
        test.gapStart()
        win().cancel()
      },
      function () { return !picker.window && Date.now() - test.gapFrom > 1000 },
      function () {
        gapTimer.running = false
        check(test.gapWorst < 200, "nor does one closed on 4 names made for its 512 globs (" + test.gapWorst + " ms, recheck165)")
      },
      function () { return !appA.connected },
      // ---- recheck181: files made in a folder as it is read, and after ----
      function () { appA.connected = true },
      function () { return appA.connected },
      function () {
        // 3000 names of 255 letters, which none of 512 globs matches, read
        // as a file is made at once, then one every 0.4 s for 4 s: each is
        // one of the filter's, and the list shows it. The shell's gaps are
        // counted from the window's making on.
        test.armed = true
        say(appA, pick({ folder: test.home + "/slow", filters: [{ name: "Slow", globs: test.slowGlobs }] }))
        test.touch(": > \"slow/first" + test.slowEnd + "\"; for i in 1 2 3 4 5 6 7 8 9 10; do sleep 0.4; : > \"slow/t${i}" + test.slowEnd + "\"; done")
      },
      function () { return !!win() && !toucher.running },
      function () { return rowOf("t10" + test.slowEnd) >= 0 && !win().loading() },
      function () {
        gapTimer.running = false
        var w = win(), shown = []
        for (var i = 1; i <= 10; i++) if (rowOf("t" + i + test.slowEnd) >= 0) shown.push(i)
        check(rowOf("first" + test.slowEnd) >= 0 && shown.length === 10 && w.count() === 11,
          "a file made in the folder as the window reads it, and one every 0.4 s after, each shows: " + w.count() + " rows")
        check(test.gapWorst < 200, "and the shell's longest gap is " + test.gapWorst + " ms, under 200 (2423 and 5858 ms with Qt's list, recheck181)")
        w.cancel()
      },
      function () { return !picker.window && !appA.connected },
      // ---- recheck181: a window closed as soon as it is asked for ----
      function () { appA.connected = true },
      function () { return appA.connected },
      function () {
        test.gapStart()
        test.armed = true
        say(appA, pick({ folder: test.home + "/slow", filters: [{ name: "Slow", globs: test.slowGlobs }] }))
        appA.connected = false
      },
      function () { return !picker.window && Date.now() - test.gapFrom > 1500 },
      function () {
        gapTimer.running = false
        test.armed = false
        check(test.gapWorst < 200, "a pick closed at once leaves the shell no gap over 200 ms from its window's making on (" + test.gapWorst + " ms; 3277 to 9689 ms with Qt's list, recheck181)")
        test.countListers()
      },
      function () { return test.listers >= 0 },
      function () { check(test.listers === 0, "and nothing of its list's reading is left: " + test.listers + " commands") },
      // ---- a list read anew for the hidden files, the order and a new folder as it reads ----
      function () { appA.connected = true },
      function () { return appA.connected },
      function () { say(appA, pick({ folder: test.home + "/slow", filters: [{ name: "Slow", globs: test.slowGlobs }] })) },
      function () { return !!win() },
      function () {
        var w = win()
        test.gapStart()
        w.toggleHidden()
        w.sortBy(w.sortField)
      },
      function () { return Date.now() - test.gapFrom > 300 },
      function () {
        win().navigate(test.scratch)
      },
      function () { return !win().loading() && rowOf("docs") >= 0 },
      function () {
        check(win().folder === test.scratch && names().indexOf("first" + test.slowEnd) < 0,
          "a list read anew for another folder shows that folder's alone")
        win().cancel()
      },
      function () { return !picker.window && Date.now() - test.gapFrom > 1500 },
      function () {
        gapTimer.running = false
        check(test.gapWorst < 200, "a list read anew for the hidden files, the order and a new folder as it reads leaves the shell no gap over 200 ms ("
          + test.gapWorst + " ms, recheck165)")
      },
      // ---- recheck181: twelve picks, each closed as its list reads ----
      function () { return !appA.connected && Date.now() - test.gapFrom > 2500 },
      function () { test.countThreads() },
      function () { return test.threads >= 0 },
      function () {
        test.threadsBefore = test.threads
        test.steps = [function () {}].concat(test.cycle(), test.steps.slice(1))
      },
      function () {
        check(test.cycles === 12, "twelve picks closed as their lists read")
        test.countListers()
        test.countThreads()
      },
      function () { return test.listers >= 0 && test.threads >= 0 },
      function () {
        check(test.listers === 0 && test.threads <= test.threadsBefore + 4, "leave nothing reading or watching a folder: " + test.listers + " commands, "
          + test.threadsBefore + " threads before and " + test.threads + " after (9 lists and 51 threads with Qt's, recheck181)")
      },
      // ---- the user's own link into a hidden folder ----
      function () { appA.connected = true },
      function () { return appA.connected },
      function () { say(appA, pick({ folder: test.home + "/Notes" })) },
      function () { return ready() },
      function () {
        test.heardBefore = heardA.length
        win().choose(rowOf("todo.md"), Qt.NoModifier)
        key(Qt.Key_Return)
      },
      function () { return !win() || win().confirm.asking },
      function () {
        var w = win()
        var asked = !!w && w.confirm.asking ? w.confirm.question : "no question: " + heardA.slice(test.heardBefore).join()
        check(asked === "“Notes” is a link to ~/.local/share/notes. Open it?" && w.confirm.yes === "Open",
          "opening through the user's own link into a hidden folder asks first: " + asked)
        if (!w) return
        check(w.confirm.choice === 0, "the question starts on Cancel (recheck165)")
        key(Qt.Key_Escape)
        check(!w.confirm.asking && !w.done, "Escape keeps the window, answering nothing")
        w.cancel()
      },
      function () { return !picker.window && !appA.connected },
      function () {
        test.heardBefore = heardA.length
        appA.connected = true
      },
      function () { return appA.connected },
      function () { say(appA, pick({ mode: "save", name: "new.md", folder: test.home + "/Notes" })) },
      function () { return !!win() && win().folder === test.home + "/Notes" },
      function () { win().accept() },
      function () { return !win() || win().confirm.asking },
      function () {
        var w = win()
        var asked = !!w && w.confirm.asking ? w.confirm.question : "no question"
        check(asked === "“Notes” is a link to ~/.local/share/notes. Save there?" && w.confirm.yes === "Save There",
          "so does saving there: " + asked)
        if (w && w.confirm.asking) {
          key(Qt.Key_Tab)
          key(Qt.Key_Return)
        }
      },
      function () { return heardA.length > test.heardBefore },
      function () {
        check(heardA[test.heardBefore] === JSON.stringify({ type: "answer", paths: [test.home + "/.local/share/notes/new.md"], filter: -1, choices: {}, hidden: false }),
          "and yes answers with where the link leads, which nova-sessiond grants: " + heardA[test.heardBefore])
      },
      function () { return !picker.window && !appA.connected },
      // recheck165: two links into hidden folders in one answer are refused.
      function () {
        test.heardBefore = heardA.length
        appA.connected = true
      },
      function () { return appA.connected },
      function () { say(appA, pick({ multiple: true, folder: test.home + "/pair" })) },
      function () { return ready() && win().count() === 2 },
      function () {
        var w = win()
        w.choose(rowOf("a.md"), Qt.NoModifier)
        w.choose(rowOf("b.txt"), Qt.ControlModifier)
        key(Qt.Key_Return)
      },
      function () { return !win() || win().confirm.asking || win().message !== "" },
      function () {
        var w = win()
        check(!!w && !w.confirm.asking && !w.done && w.message.indexOf("More than one link") === 0 && heardA.length === test.heardBefore,
          "an answer through two links into hidden folders is refused, not asked about one: "
          + (w ? (w.confirm.asking ? w.confirm.question : w.message) : heardA.slice(test.heardBefore).join()))
        if (w) w.cancel()
      },
      function () { return !picker.window && !appA.connected },
      // recheck181-R5: a link out of its folder, marked in the list, is
      // asked about; one within its folder is not.
      function () {
        test.heardBefore = heardA.length
        appA.connected = true
      },
      function () { return appA.connected },
      function () { say(appA, pick({ mode: "folder", folder: test.home + "/Downloads" })) },
      function () { return ready() && rowOf("Exports") >= 0 && rowOf("latest") >= 0 },
      function () {
        var w = win(), rows = w.folderList ? w.folderList.rows : null
        var marked = function (n) { return !!rows && rows.get(rowOf(n)).fileIsLink === true }
        var arrow = function (n) {
          var found = false
          var look = function (item) {
            if (!item || found) return
            if (item.visible && item.text === String.fromCodePoint(0xF005C)) found = true
            for (var c = 0; c < item.children.length; c++) look(item.children[c])
          }
          look(w.fileList.itemAtIndex(rowOf(n)))
          return found
        }
        check(marked("Exports") && marked("latest") && !marked("2026") && arrow("Exports") && arrow("latest") && !arrow("2026"),
          "a link is marked in the list with a small arrow, a folder is not")
        w.choose(rowOf("Exports"), Qt.NoModifier)
        w.accept()
      },
      function () { return !win() || win().confirm.asking || heardA.length > test.heardBefore },
      function () {
        var w = win()
        var asked = !!w && w.confirm.asking ? w.confirm.question : "no question: " + heardA.slice(test.heardBefore).join()
        check(asked === "“Exports” is a link to ~/Documents. Choose it?", "choosing a link out of its folder asks first, naming where it leads: " + asked)
        if (!w) return
        key(Qt.Key_Escape)
        w.choose(rowOf("latest"), Qt.NoModifier)
        w.accept()
      },
      function () { return heardA.length > test.heardBefore || (!!win() && win().confirm.asking) },
      function () {
        check(heardA[test.heardBefore] === JSON.stringify({ type: "answer", paths: [test.home + "/Downloads/latest"], filter: -1, choices: {}, hidden: false }),
          "a link to a folder beside it is answered unasked: " + (heardA[test.heardBefore] || (win() ? win().confirm.question : "")))
        if (win()) win().cancel()
      },
      function () { return !picker.window && !appA.connected },
      function () { unlock.running = true },
      function () { return !unlock.running }
    ]
    next.start()
  }
}
