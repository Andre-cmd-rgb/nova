// platform: wayland
// warns: PeerClosedError
// warns: QWaylandTextInputv3
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import "lib"
import "plugins/file-picker/FilePickerModel.js" as Model

// Nova's file picker, as nova-sessiond talks to it on its socket: a pick of
// each kind, answered with the very line the backend reads, and the window
// driven as a person drives it, by clicks and keys; and the rules in
// FilePickerModel.js, apart. Pictures go to CI's.
ShellRoot {
  id: test

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    check(ok, what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  // By its address, as the shell makes a service.
  Loader {
    id: loader
    source: "file://" + Quickshell.env("TEST_PLUGINS") + "/file-picker/FilePicker.qml"
  }
  readonly property var picker: loader.item
  readonly property var win: picker ? picker.window : null

  readonly property string home: Quickshell.env("HOME")
  readonly property string scratch: home + "/scratch"
  property var heard: []
  property var heardB: []

  component App: Socket {
    path: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/file-picker.sock"
    function say(line) {
      write(line + "\n")
      flush()
    }
  }
  App {
    id: app
    parser: SplitParser { onRead: data => test.heard = test.heard.concat([data]) }
  }
  App {
    id: other
    parser: SplitParser { onRead: data => test.heardB = test.heardB.concat([data]) }
  }

  // ---- the steps ------------------------------------------------------------

  Waiter {
    id: waiter
    seconds: 10
  }

  property var steps: []
  function go() {
    if (steps.length === 0) {
      console.log("DONE")
      Qt.quit()
      return
    }
    const step = steps.shift()
    if (step.ready) waiter.when(step.ready, step.what, () => {
      check(true, step.what)
      go()
    })
    else if (step.script) {
      sh.command = ["sh", "-euc", step.script, "sh", test.home, "/tmp/nova-shots/capture"]
      sh.running = true
    } else {
      step()
      go()
    }
  }

  function until(ready, what) { return { ready: ready, what: what } }
  function run(script) { return { script: script } }
  // The window as it is, among CI's pictures, a moment after for what fades in.
  function picture(name) { return run("sleep 0.5; grim \"$2/" + name + ".png\"") }

  Process {
    id: sh
    onExited: code => {
      if (code !== 0) test.check(false, "a script of the test's ends well: " + command[2])
      test.go()
    }
  }

  function pick(extra) {
    return JSON.stringify(Object.assign({ type: "pick", mode: "open", multiple: false, title: "", app: "", accept: "", folder: test.scratch,
      name: "", select: "", files: [], filters: [], filter: 0, choices: [], places: test.places, hidden: false }, extra))
  }

  // A pick asked for, and its window there with its folder read.
  function asked(extra) {
    return [
      () => app.connected = true,
      until(() => app.connected && !test.win, "the picker listens"),
      () => {
        test.heard = []
        app.say(pick(extra))
      },
      until(() => test.win && test.win.folderList.found !== "", "a window for " + (extra.title || extra.mode || "open"))
    ]
  }

  function answered(want, what) {
    return [
      until(() => test.heard.length > 0 && !test.win && !app.connected, "the window goes as it answers"),
      () => same(test.heard, [want], what)
    ]
  }
  function answer(paths, filter, choices, hidden) {
    return JSON.stringify({ type: "answer", paths: paths, filter: filter ?? -1, choices: choices || {}, hidden: !!hidden })
  }

  function names() {
    const all = []
    for (let i = 0; i < win.count(); i++) all.push(win.nameAt(i))
    return all
  }
  function rowOf(name) { return names().indexOf(name) }
  function placeRows(item) {
    return Array.from(item.children).reduce((all, child) => all.concat(child.glyph && child.label ? [child] : placeRows(child)), [])
  }
  function at(name) { return test.scratch + "/" + name }
  function key(code, text, modifiers) {
    return win.handleKey({ key: code, text: text || "", modifiers: modifiers || Qt.NoModifier, accepted: false })
  }
  function click(name, modifiers) { win.choose(rowOf(name), modifiers || Qt.NoModifier) }

  readonly property var places: [
    { label: "Home", path: test.home, glyph: "home" },
    { label: "Pictures", path: test.scratch + "/Pictures", glyph: "pictures" },
    { label: "Computer", path: "/", glyph: "computer" }
  ]
  readonly property var filters: [{ name: "Images", globs: ["*.png", "*.jpg"] }, { name: "All files", globs: ["*"] }]

  readonly property string make: `cd "$1"; mkdir -p "$2" scratch/docs scratch/empty scratch/locked scratch/Pictures .local/state/nova .local/share/notes
    swaymsg -q output HEADLESS-1 resolution 1920x1200 scale 1.5
    echo t >.local/share/notes/todo.md; ln -s .local/share/notes Notes
    mkdir -p Documents Downloads/2026; echo r >Documents/report.txt; ln -s ../Documents Downloads/Exports; ln -s 2026 Downloads/latest
    ln -s ../.local/share/notes/todo.md Downloads/todo.md; ln -s ../Documents/report.txt Downloads/report.txt
    printf 'hidden=0\\nFirefox\\t%s/Downloads\\nWriter\\t%s/Documents\\nGimp\\t%s/Documents\\nFiles\\t%s\\n' "$1" "$1" "$1" "$1" >.local/state/nova/file-picker
    cd scratch; echo a >a.txt; echo bb >b.txt; echo pdf >report.pdf; echo md >'Café notes.md'; echo h >.hidden.txt; echo w >'we#ird?%.txt'
    echo i >docs/inner.txt; : >part10.txt; : >part9.txt; ln -s nothing broken; mkfifo pipe
    mkdir ../Odd ../Unread; : >"../Unread/$(printf 'caf\\351.txt')"; echo o >"../Odd/$(printf 'an invoice\\nfrom \\342\\200\\256fdp.txt')"
    magick -size 300x200 gradient:orange-navy Photo.PNG; cp Photo.PNG Sunset.jpg; cp Photo.PNG Pictures/one.png; chmod 000 locked`

  Component.onCompleted: {
    rules()
    steps = [run(make), until(() => test.picker, "the picker is made")].concat(opening(), saving(), folders(), links(), rest(),
      [run('chmod 755 "$1/scratch/locked"; swaymsg -q output HEADLESS-1 resolution 1280x720 scale 1')])
    Qt.callLater(go)
  }

  // ---- the rules --------------------------------------------------------------

  function rules() {
    const m = Model
    same(["not json", '{"type":"later"}', "[1]", '{"type":"pick","mode":"nope","folder":"/x"}', '{"type":"pick","mode":"open","folder":"x"}'].map(m.parse),
      [null, null, null, null, null], "a line that is not a pick is none")
    const plain = m.parse('{"type":"pick","mode":"folder","folder":"/a/./b/","filter":9}')
    same([plain.folder, plain.filter, plain.title, plain.accept, plain.places], ["/a/b", 0, "Choose a folder", "Choose", []], "what a pick leaves out is made plain")
    same(m.crumbs("/h/u/Pictures", "/h/u"), [{ label: "Home", path: "/h/u" }, { label: "Pictures", path: "/h/u/Pictures" }], "a trail from home")
    same(m.crumbs("/a/b/c/d/e/f", "/h").map(c => c.label + c.path), ["//", "…/a/b/c", "d/a/b/c/d", "e/a/b/c/d/e", "f/a/b/c/d/e/f"], "a long one without its middle")
    same([m.join("/", "a"), m.join("/x", "a"), m.parent("/x/y"), m.parent("/x"), m.parent("/")], ["/a", "/x/a", "/x", "/", "/"], "paths")
    same(["~", "~/x", "/y/../z", "docs", ".."].map(t => m.resolveLocation(t, "/h", "/f")), ["/h", "/h/x", "/z", "/f/docs", "/"], "a path as it is typed")
    same([m.nameProblem("a.b"), m.nameProblem(""), m.nameProblem("a/b"), m.nameProblem("..")].map(p => p === ""), [true, false, false, false], "what a name may not be")
    const png = ["*.png"], jpg = ["*.jpg", "*.jpeg"]
    same([m.swapExtension("a.PNG", png, jpg), m.swapExtension("a.txt", png, jpg), m.swapExtension("a.png", png, ["*"]), m.swapExtension("a.tar.gz", ["*.tar.gz"], png)],
      ["a.jpg", "a.txt", "a.png", "a.png"], "the extension follows the filter")
    const now = new Date(2026, 10, 20, 15, 30).getTime()
    same([m.dateLabel(new Date(2026, 10, 20, 14, 2), now), m.dateLabel(new Date(2026, 10, 19, 9, 10), now), m.dateLabel(new Date(2026, 2, 12), now),
      m.dateLabel(new Date(2025, 2, 12), now)], ["Today 14:02", "Yesterday 09:10", "12 Mar", "12 Mar 2025"], "dates")
    same([0, 812, 4000, 1200000, 15400, 999999, 2500000000].map(m.sizeLabel), ["0 B", "812 B", "4 kB", "1.2 MB", "15 kB", "1 MB", "2.5 GB"], "sizes")
    same(m.oneLine("a\u202eb\n\nc", 20), "a b c", "a name on one line, nothing unseen in it")
    same([m.crumbs("/h/a\n\u202eb", "/h")[1].label, m.recent("A\t/x/a\nB\t/y/c\u202ed", []).map(r => r.label)], ["a b", ["a", "c d"]], "nor in the trail and the folders used last")
    same(m.oneLine("x".repeat(30), 11), "xxxxx…xxxxx", "and a long one without its middle")
    const lines = ["0/0/1/1.5/Zed", "1/0/1/1.5/An old Zebra.txt", "1/1/2000/1.5/Café.md"]
    same([m.matching(lines, "ze").length, m.matching(lines, "cafe").map(m.nameOf), m.matching(lines, "zeb old").map(m.nameOf), m.bestMatch(lines, "a", false), m.bestMatch(lines, "x", true)],
      [2, ["Café.md"], ["An old Zebra.txt"], 1, 0], "names found by any of their words, accents and case aside")
    same(m.entry(lines[2]), { name: "Café.md", folder: false, link: true, size: 2000, time: 1500, suffix: "md" }, "a line of a folder")
  }

  // ---- opening files ------------------------------------------------------------

  function opening() {
    return asked({ app: "Photo Editor", title: "Import pictures", accept: "Import", multiple: true, filters: test.filters, select: at("Sunset.jpg") }).concat([
      () => {
        same(names(), ["docs", "empty", "locked", "Pictures", "Photo.PNG", "Sunset.jpg"], "the folders, then the files the filter takes, a link to nothing and a pipe left out")
        same([win.title, win.chosenPaths], ["Import pictures", [at("Sunset.jpg")]], "the app's words, and the file it was on")
        same([win.place, win.recent.map(r => r.label)], [test.home, ["Downloads", "Documents"]], "the place it is in, and the folders used last, each once")
        same(Array.from(new Set(placeRows(win.contentItem).map(row => row.height))), [Commons.Style.spacing.rowHeight], "a place's row is as high as a page's in Settings")
        click("Photo.PNG", Qt.ControlModifier)
      },
      picture("picker-open"),
      () => {
        same(win.chosenPaths.length, 2, "Ctrl adds a file")
        win.chooseFilter(1)
      },
      until(() => rowOf("a.txt") > 0, "all files with the other filter"),
      () => {
        same(names().filter(n => n.startsWith("part")), ["part9.txt", "part10.txt"], "9 comes before 10")
        same(win.canAccept, false, "nothing is chosen any more")
        key(Qt.Key_H, "", Qt.ControlModifier)
      },
      until(() => rowOf(".hidden.txt") >= 0, "Ctrl+H shows hidden files"),
      () => {
        key(Qt.Key_H, "", Qt.ControlModifier)
        win.sortBy(Model.BY_SIZE)
      },
      until(() => names()[4] === "Photo.PNG" && rowOf(".hidden.txt") < 0, "a column sorts, the largest first"),
      () => win.sortBy(Model.BY_SIZE),
      until(() => names()[4] === "part9.txt", "and again the other way, folders still first"),
      () => win.sortBy(Model.BY_NAME),
      until(() => names()[4] === "a.txt", "and by name"),

      // ---- finding
      () => key(Qt.Key_C, "c"),
      until(() => win.count() === 4, "typing finds: docs, locked, Pictures and Café"),
      () => {
        same([win.findInput.activeFocus, win.chosenPaths], [true, [at("Café notes.md")]], "the one that begins so is chosen")
        win.findInput.text = "zz"
      },
      until(() => win.count() === 0, "nothing of a name that is not there"),
      picture("picker-nothing-found"),
      () => {
        same(win.canAccept, false, "and nothing to open")
        key(Qt.Key_Escape)
      },
      until(() => win.count() > 8 && !win.done, "Esc shows all again, and does not give up"),

      // ---- by keys
      () => {
        key(Qt.Key_Home)
        same(win.chosenPaths, [at("docs")], "Home is the first")
        key(Qt.Key_Down, "", Qt.ShiftModifier)
        same(win.chosenPaths.length, 2, "Shift runs on")
        key(Qt.Key_Up)
        key(Qt.Key_Return)
      },
      until(() => win.folder === at("docs") && win.count() === 1, "Return goes into a folder"),
      () => key(Qt.Key_Left, "", Qt.AltModifier),
      until(() => win.folder === test.scratch && win.count() > 1, "Alt+Left goes back"),
      () => key(Qt.Key_Right, "", Qt.AltModifier),
      until(() => win.folder === at("docs") && win.count() === 1, "Alt+Right goes forward"),
      () => key(Qt.Key_Backspace),
      until(() => win.folder === test.scratch && win.count() > 1, "Backspace goes up"),
      () => {
        same(key(Qt.Key_Slash, "/") && win.locationInput.visible && win.locationInput.text, "/", "a / begins a path")
        win.locationInput.text = "~/scratch/nowhere"
        win.locationInput.accepted()
      },
      until(() => win.message === "There is no such file or folder.", "a path that is not there is said"),
      () => {
        win.locationInput.text = "~/scratch/docs"
        win.locationInput.accepted()
      },
      until(() => win.folder === at("docs") && !win.locating, "a path typed is gone to"),
      () => win.navigate(test.scratch),
      until(() => win.count() > 1, "and back"),

      // ---- what is in the folder changes
      () => click("b.txt"),
      run("echo n >\"$1/scratch/aa.txt\""),
      until(() => rowOf("aa.txt") > 0, "a file made meanwhile is there"),
      () => same([win.chosenPaths, win.nameAt(win.at)], [[at("b.txt")], "b.txt"], "the choice stays, and the keys on it"),
      run("rm \"$1/scratch/aa.txt\""),
      until(() => rowOf("aa.txt") < 0, "and one removed is gone"),
      () => {
        focusRound()
        click("we#ird?%.txt")
        win.selectAll()
        same([win.chosenPaths.length, win.chosenPaths.includes(at("docs"))], [9, false], "Ctrl+A takes the files, not the folders")
        click("we#ird?%.txt")
        click("a.txt", Qt.ControlModifier)
        key(Qt.Key_Return)
      }
    ], answered(answer([at("we#ird?%.txt"), at("a.txt")], 1), "the answer: the paths as they are, the filter"))
  }

  // Every control by TAB, each with a name for a screen reader.
  function focusRound() {
    win.fileList.forceActiveFocus()
    const seen = []
    for (let item = win.fileList.nextItemInFocusChain(true); item && item !== win.fileList && seen.length < 60; item = item.nextItemInFocusChain(true))
      seen.push(item.Accessible.name || item.text || "")
    for (const wanted of ["Home", "Pictures", "Downloads", "Back", "Find in this folder", "Hidden files", "Sort by Name", "Sort by Modified", "Cancel", "Import"])
      check(seen.includes(wanted), "TAB reaches " + wanted + (seen.includes(wanted) ? "" : ": " + seen.join(", ")))
  }

  // ---- saving ---------------------------------------------------------------------

  function saving() {
    return asked({ mode: "save", app: "Writer", name: "report.pdf", filters: [{ name: "PDF", globs: ["*.pdf"] }, { name: "Text", globs: ["*.txt"] }],
      choices: [{ id: "encoding", label: "Encoding", options: [{ id: "utf8", label: "UTF-8" }, { id: "latin1", label: "Western" }], value: "utf8" },
        { id: "bom", label: "Write a byte order mark", options: [], value: "false" }] }).concat([
      until(() => win.nameInput.activeFocus, "the name has the keys"),
      () => {
        same([win.nameInput.text, win.nameInput.selectedText], ["report.pdf", "report"], "its stem chosen")
        win.chooseFilter(1)
        same(win.nameInput.text, "report.txt", "its extension follows the filter")
      },
      until(() => rowOf("a.txt") > 0, "the filter's files"),
      run("swaymsg -q '[title=.*] floating enable'"),
      picture("picker-save"),
      () => {
        win.nameInput.text = "a/b"
        win.accept()
        check(win.message.includes("/") && !win.done, "a name that will not do is said: " + win.message)
        win.nameInput.text = "docs"
        win.accept()
      },
      until(() => win.folder === at("docs"), "the name of a folder goes into it"),
      () => {
        same([win.nameInput.text, win.nameInput.activeFocus], ["", true], "for a name to be typed")
        win.goBack()
      },
      until(() => rowOf("a.txt") > 0, "and back"),
      () => {
        click("a.txt")
        same(win.nameInput.text, "a.txt", "a click on a file takes its name")
        win.accept()
      },
      until(() => win.confirm.asking, "a file there already is asked about"),
      picture("picker-replace"),
      () => {
        same([win.confirm.question, win.confirm.choice], ["“a.txt” already exists in “scratch”. Replace it?", 0], "by its name, on Cancel")
        key(Qt.Key_Escape)
        same([win.confirm.asking, win.done, win.nameInput.activeFocus], [false, false, true], "Esc keeps it, and the name has the keys")
        win.startNaming()
        same([win.newInput.text, win.newInput.activeFocus], ["New folder", true], "a new folder has a name to start with")
        win.newInput.text = "docs"
        win.newInput.accepted()
      },
      until(() => win.message === "“docs” already exists.", "one that is there is said"),
      () => {
        win.newInput.text = "New folder"
        win.newInput.accepted()
      },
      until(() => win.folder === at("New folder") && win.folderList.found === "open", "a new folder is made and gone into"),
      picture("picker-empty"),
      () => win.navigate(test.home + "/Odd"),
      until(() => win.count() === 1, "a folder with a name made to mislead"),
      () => {
        same(win.fileList.itemAtIndex(0).name, "an invoice from fdp.txt", "which is shown on one line, nothing turned round")
        win.choose(0, Qt.NoModifier)
        win.accept()
      },
      until(() => win.confirm.asking, "asked about"),
      () => {
        same(win.confirm.question, "“an invoice from fdp.txt” already exists in “Odd”. Replace it?", "the same in the question")
        key(Qt.Key_Escape)
      },
      () => win.navigate(at("locked")),
      until(() => win.folderList.found === "locked", "a folder that may not be read is known"),
      () => win.navigate(at("gone")),
      until(() => win.folderList.found === "gone", "and one that is gone"),
      () => win.navigate(test.scratch),
      until(() => rowOf("a.txt") > 0, "back again"),
      () => {
        win.nameInput.text = "a.txt"
        win.setChoice("bom", "true")
        win.setChoice("encoding", "latin1")
        win.accept()
      },
      until(() => win.confirm.asking, "asked again"),
      () => {
        key(Qt.Key_Tab)
        key(Qt.Key_Return)
      }
    ], answered(answer([at("a.txt")], 1, { encoding: "latin1", bom: "true" }), "Replace answers, with the app's own options"))
  }

  // ---- folders, and several files into one -------------------------------------------

  function folders() {
    const sixty = Array.from({ length: 60 }, (x, i) => "Holiday photo " + i + ".jpg")
    return asked({ mode: "folder", folder: test.scratch }).concat([
      until(() => win.fileList.activeFocus, "the list has the keys"),
      () => {
        click("a.txt")
        same(win.chosenPaths, [], "a file is shown, and not for choosing")
        key(Qt.Key_Down)
        key(Qt.Key_Down)
        same(win.chosenPaths, [at("empty")], "the keys pass over files")
        key(Qt.Key_A, "a")
      },
      until(() => win.findInput.text === "a" && win.chosenPaths.length === 0, "finding passes over them too"),
      () => win.findInput.accepted(),
      run("sleep 0.5"),
      () => {
        same([!!win, test.heard], [true, []], "and Return there, with none found, does not choose the whole folder")
        win.findInput.text = ""
      },
      until(() => win.count() > 8, "all again"),
      () => win.accept()
    ], answered(answer([test.scratch]), "with none chosen, the folder shown"),
    asked({ mode: "save-files", files: sixty }), [
      () => click("docs"),
      picture("picker-save-files"),
      () => win.accept()
    ], answered(answer([at("docs")]), "save-files: the folder for them"))
  }

  // ---- links -----------------------------------------------------------------------------

  function links() {
    const notes = test.home + "/.local/share/notes", down = test.home + "/Downloads"
    return asked({ folder: test.home + "/Notes" }).concat([
      until(() => rowOf("todo.md") === 0, "through a link into a hidden folder"),
      () => {
        click("todo.md")
        win.accept()
      },
      until(() => win.confirm.asking, "an answer through it is asked about"),
      () => {
        same([win.confirm.question, win.confirm.choice], ["“Notes” is a link to ~/.local/share/notes. Open it?", 0], "by where it leads, on Cancel")
        key(Qt.Key_Tab)
        key(Qt.Key_Return)
      }
    ], answered(answer([notes + "/todo.md"]), "and answered as where it leads"),
    asked({ mode: "save", name: "new.md", folder: test.home + "/Notes" }), [
      () => win.accept(),
      until(() => win.confirm.asking && win.confirm.yes === "Save there", "so is saving through it"),
      () => {
        key(Qt.Key_Escape)
        win.cancel()
      }
    ], answered('{"type":"cancel"}', "and given up"),
    asked({ folder: down, multiple: true }), [
      () => {
        click("todo.md")
        click("report.txt", Qt.ControlModifier)
        win.accept()
      },
      until(() => win.message.startsWith("Two or more of these are links"), "two links that lead elsewhere are refused"),
      () => win.cancel()
    ], answered('{"type":"cancel"}', "nothing is answered"),
    asked({ mode: "folder", folder: down }), [
      () => {
        click("Exports")
        win.accept()
      },
      until(() => win.confirm.asking, "a link out of its folder is asked about"),
      () => {
        same(win.confirm.question, "“Exports” is a link to ~/Documents. Choose it?", "by where it leads")
        key(Qt.Key_Escape)
        click("latest")
        win.accept()
      }
    ], answered(answer([down + "/latest"]), "one beside its folder is not"))
  }

  // ---- the rest -----------------------------------------------------------------------------

  function titles() { return picker.windows.filter(w => w.visible).map(w => w.title) }

  function rest() {
    return asked({ folder: test.home + "/Unread" }).concat([
      () => {
        win.choose(0, Qt.NoModifier)
        win.accept()
      },
      until(() => win.message.startsWith("That is gone, or its name"), "a file whose name can't be told to the app is said, and nothing else is answered"),
      () => win.cancel()
    ], answered('{"type":"cancel"}', "given up"), asked({ title: "First" }), [
      () => other.connected = true,
      until(() => other.connected, "another app asks"),
      () => other.say(pick({ title: "Second", mode: "folder" })),
      until(() => titles().length === 2, "and has a window of its own beside it"),
      picture("picker-two"),
      () => {
        same(titles(), ["First", "Second"], "each by its own words")
        win.visible = false
      },
      until(() => test.heard.length > 0 && !app.connected, "closed by the window manager"),
      () => same([test.heard, test.heardB], [['{"type":"cancel"}'], []], "one is given up, and the other is not"),
      until(() => test.win && test.win.title === "Second", "which stays"),
      () => other.connected = false,
      until(() => !test.win && test.picker.picks.length === 0, "which goes with the app"),
      () => same(test.heardB, [], "and nothing is said"),
      () => app.connected = true,
      until(() => app.connected, "connected again"),
      () => app.say("this is not json"),
      until(() => !app.connected && !test.win, "a line that is not a pick ends the connection"),

      // Text twice as large.
      () => Commons.Color.shellValues = { "font.base-size": "24" }
    ], asked({ mode: "save", app: "Writer", name: "A report with quite a long name.pdf", filters: test.filters, filter: 1 }), [
      run("swaymsg -q '[title=.*] floating enable'"),
      picture("picker-large-text"),
      () => {
        const wide = item => item.visible && item.width > 0
        check(wide(win.fileList) && win.fileList.height >= 2 * win.rowHeight, "with text twice as large the files still have room: " + win.fileList.height)
        win.cancel()
      }
    ], answered('{"type":"cancel"}', "the last one given up"))
  }
}
