// platform: wayland
// warns: QWaylandTextInputv3
// warns: Module path contains invalid characters
// stub: bin/wl-paste clipboard-watch
// stub: bin/wl-copy record
// stub: bin/nova-clipboard-capture record
// stub: bin/nova-clipboard-paste record
// stub: bin/nova-clipboard-open record
// stub: bin/nova-launch record
import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/clipboard" as Clipboard
import "plugins/clipboard/ClipboardHistory.js" as ClipboardHistory

// The clipboard: what its history keeps and shows, the history in its file, and
// the picker over it: pasting, copying, opening, taking out and clearing, by
// keyboard. What it takes out is gone from the disk too.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property string state: home + "/.local/state/nova/"
  readonly property string runtime: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/"

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  Waiter { id: waiter; seconds: 10 }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(model)

  // ------------------------------------------------------------- the entries

  function text(words) { return { type: "text", text: words } }

  function model() {
    const list = ClipboardHistory.parse(JSON.stringify([text("one"), text(" \n"), { type: "image", path: "/c/a.png", at: 5 }, { type: "image" }, null, "bare", { type: "video", path: "/v" }, text(3)]))
    check(JSON.stringify(list) === '[{"type":"text","text":"one"},{"type":"image","path":"/c/a.png","at":5}]', "the history is its texts and pictures, and nothing else its file may hold")
    check(ClipboardHistory.parse("no json").length === 0 && ClipboardHistory.parse("{}").length === 0, "a file that cannot be read is none")

    const more = ClipboardHistory.added([text("a"), text("b"), text("c")], text("b"), 3)
    check(more.map(entry => entry.text).join("") === "bac" && ClipboardHistory.added(more, text("d"), 3).map(entry => entry.text).join("") === "dba", "a copy goes on top, once, and the oldest falls off the end")
    const pictures = ClipboardHistory.added(Array.from({ length: 80 }, (none, i) => ({ type: "image", path: "/c/" + i })), text("a"), 300)
    const long = ClipboardHistory.added(Array.from({ length: 9 }, (none, i) => text(i + "b".repeat(1000000))), text("a"), 300)
    check(pictures.length === 51 && pictures[50].path === "/c/49" && long.length === 5 && long[4].text[0] === "3",
      "no more than 50 pictures, and some MB of text (" + pictures.length + ", " + long.length + ")")

    const now = new Date(2026, 0, 7, 15, 0).getTime()
    const at = (day, hour) => new Date(2026, 0, day, hour, 5).getTime() / 1000
    const entries = [
      { type: "image", path: "/c/a.png", at: at(7, 14) }, Object.assign(text("  Hello\n\tWorld "), { at: at(6, 9) }), Object.assign(text("https://example.org/a"), { at: new Date(2025, 11, 5).getTime() / 1000 }),
      text("file:///home/me/cat%20one.JPG"), text("file:///home/me/a.txt\r\nfile://localhost/home/me/b%zz.txt\nno file")
    ]
    const views = ClipboardHistory.views(entries, now, true)
    check(views.map(view => [view.kind, view.label, view.when, view.picture].join("|")).join("; ")
      === "image|Picture|14:05|/c/a.png; text|Hello World|Tue|; link|https://example.org/a|5 Dec|; file|cat one.JPG||/home/me/cat one.JPG; file|2 files||",
      "a row for each, with when it was copied (" + views.map(view => [view.kind, view.label, view.when].join("|")).join("; ") + ")")
    check(ClipboardHistory.views(entries, now, false)[0].when === "2:05 PM", "on the clock's hours")
    check(views[1].whole === "  Hello\n\tWorld " && views[4].whole === "/home/me/a.txt\n/home/me/b%zz.txt", "and the whole of it beside them")
    check(views.map(view => view.files).join() === "false,false,false,true,false", "what is files and nothing else can be pasted as files")
    const places = query => ClipboardHistory.rows(views, query, 50).map(view => view.place).join("")
    check(places("") === "01234" && places("world HELLO") === "1" && places("screenshot") === "0" && places("cat one") === "3" && places("nope") === "" && ClipboardHistory.rows(views, "", 2).length === 2,
      "a search finds every word typed, in any case")
    const big = ClipboardHistory.views([text("line of text\n".repeat(2000))], now, true)[0]
    check(big.whole.length <= 8192 && big.whole.endsWith("line of text"), "a huge text is shown up to a line's end")

    seed.running = true
  }

  // ------------------------------------------------------------- the picker

  // Seven entries: two texts, a link, a picture of 2000 by 2000 in the store, a
  // picture's file, and two more texts.
  readonly property var seeded: [
    text("newest"), text("  two\n\tlines \n"), text("https://example.org"), { type: "image", path: state + "clipboard-images/p.png" },
    text("file://" + home + "/photo.png"), text("gone soon"), text("last")
  ]
  Process {
    id: seed
    command: ["bash", "-c", 'mkdir -p "$1/clipboard-images" "$2/clipboard" && vips black "$1/clipboard-images/p.png" 2000 2000 && cp "$1/clipboard-images/p.png" ~/photo.png && printf "%s\\n" "$3" >"$1/clipboard-history.json" && chmod 600 "$1/clipboard-history.json"',
      "bash", test.state, test.runtime, JSON.stringify(test.seeded)]
    onExited: code => {
      test.check(code === 0, "a history on disk")
      holder.active = true
      waiter.when(() => test.calls().includes("nova-clipboard-capture tidy"), "pictures no entry names are tidied away as the shell starts", test.begin)
    }
  }

  Loader {
    id: holder
    active: false
    sourceComponent: Clipboard.Clipboard {}
  }
  readonly property var clipboard: holder.item

  FileView { id: callsFile; path: test.home + "/stub-calls"; blockAllReads: true; printErrors: false }
  function calls() {
    callsFile.reload()
    return callsFile.text().trim().split("\n").filter(Boolean)
  }

  // Everything the clipboard is made of, by what <wanted> says of it.
  function parts(wanted) {
    const found = []
    const walk = object => {
      if (!object) return
      if (wanted(object)) found.push(object)
      for (const list of [object.data, object.contentItem && object.contentItem !== object.parent ? [object.contentItem] : null]) for (let i = 0; list && i < list.length; i++) if (list[i] !== object.parent) walk(list[i])
    }
    walk(clipboard)
    return Array.from(new Set(found))
  }
  function history() { return parts(object => object.limit === 300 && object.entries !== undefined)[0] }

  function press(key, modifiers) {
    clipboard.rowKeys({ key: key, modifiers: modifiers || Qt.NoModifier, accepted: false })
  }

  function begin() {
    clipboard.open()
    check(clipboard.found.length === 7 && clipboard.cursor === 0 && clipboard.chosen.label === "newest", "the picker opens on the newest")
    const hint = parts(object => String(object.text).startsWith("Return pastes"))[0]
    waiter.when(() => hint.width > 0, "the keys are shown", () => {
      check(hint.lineCount === 2 && !hint.truncated, "its keys are said whole, in two lines")
      input.parent = parts(object => object.surfaceName === "nova-clipboard")[0].contentItem
      const focused = () => hint.Window.window.activeFocusItem
      waiter.when(() => focused() && focused().cursorPosition !== undefined, "the search has the keys", edits)
    })
  }

  // QtTest's key presses, to the picker's window.
  TestCase {
    id: input
    name: "input"
    when: false
  }

  function edits() {
    for (const key of ["l", "a", "a", "s", "t", Qt.Key_Left, Qt.Key_Left, Qt.Key_Left, Qt.Key_Delete]) input.keyClick(key)
    check(clipboard.query === "last" && history().entries.length === 7, "with the caret among the letters, Delete takes out a letter and no entry (" + clipboard.query + ")")
    input.keyClick(Qt.Key_Escape)
    check(clipboard.query === "" && clipboard.opened, "Escape clears the search")
    moves()
  }

  function moves() {
    press(Qt.Key_Up)
    check(clipboard.chosen.label === "last", "the arrows go round the ends")
    press(Qt.Key_Home)
    press(Qt.Key_Down)
    press(Qt.Key_Down)
    press(Qt.Key_Down)
    const pictures = () => parts(object => object.fillMode !== undefined && object.sourceSize !== undefined && object.visible && String(object.source) !== "")
    waiter.when(() => pictures().length >= 3 && pictures().every(picture => picture.status === Image.Ready), "the pictures are shown, in their rows and beside them", () => {
      const sizes = pictures().map(picture => picture.implicitWidth)
      check(pictures().every(picture => String(picture.source).startsWith("file://" + runtime + "pictures/")) && sizes.every(size => size > 0 && size < 1500),
        "from thumbnails, never the picture itself (" + sizes.join(", ") + ")")
      uses()
    })
  }

  function uses() {
    const paste = (row, modifiers, call, what, then) => {
      const before = calls().length
      clipboard.open()
      clipboard.moveTo(row)
      press(Qt.Key_Return, modifiers)
      check(!clipboard.opened, what + ": the picker closes")
      waiter.when(() => calls().length > before, what, () => {
        check(calls()[before] === call, what + " (" + calls()[before] + ")")
        then()
      })
    }
    const files = runtime + "clipboard/"
    paste(0, Qt.NoModifier, "nova-clipboard-paste", "Return pastes a text", () =>
      paste(0, Qt.ShiftModifier, "nova-clipboard-paste --copy-only", "Shift+Return copies it", () =>
        paste(1, Qt.AltModifier, "nova-clipboard-open text " + files + Qt.md5("  two\n\tlines \n") + ".txt", "Alt+Return opens it", () =>
          paste(3, Qt.NoModifier, "nova-clipboard-paste image/png " + state + "clipboard-images/p.png", "Return pastes a picture", () =>
            paste(3, Qt.AltModifier, "nova-clipboard-open image " + state + "clipboard-images/p.png", "Alt+Return opens a picture", () =>
              paste(4, Qt.AltModifier, "nova-launch -- xdg-open " + home + "/photo.png", "Alt+Return opens a file", () =>
                paste(4, Qt.NoModifier, "nova-clipboard-paste text/uri-list", "Return pastes it as a file", over)))))))
  }

  // Another window comes up while the picker is open.
  function over() {
    const window = parts(object => object.surfaceName === "nova-clipboard")[0]
    const before = calls().length
    window.hyprland = { activeToplevel: { address: "a1" } }
    clipboard.open()
    window.hyprland = { activeToplevel: { address: "b2" } }
    press(Qt.Key_Return, Qt.NoModifier)
    waiter.when(() => calls().length > before, "a paste", () => {
      check(calls()[before] === "nova-clipboard-paste --into a1", "a paste is for the window the picker was opened over (" + calls()[before] + ")")
      window.hyprland = null
      removes()
    })
  }

  Process {
    id: listing
    property var then: null
    property string said: ""
    command: ["bash", "-c", 'ls "$1/clipboard-images" "$2/clipboard" 2>/dev/null | paste -sd " "; cat "$1/clipboard-history.json"; stat -c "rights %a" "$1/clipboard-history.json"', "bash", test.state, test.runtime]
    stdout: StdioCollector { onStreamFinished: listing.said = text }
  }
  // What is on the disk, once it is as <wanted>.
  function onDisk(wanted, what, then) {
    waiter.when(() => {
      if (wanted(listing.said)) return true
      if (!listing.running) listing.running = true
      return false
    }, what, () => {
      check(true, what)
      then()
    })
  }

  function removes() {
    clipboard.open()
    history().add('{"type":"text","text":"just now"}')
    check(clipboard.found.length === 8 && clipboard.found[0].label === "just now" && /^\d\d:\d\d$/.test(clipboard.found[0].when), "a copy made while it is open is there at once")
    history().add('no json')
    check(clipboard.found.length === 8, "what is no entry is none")
    clipboard.moveTo(4)
    check(clipboard.chosen.kind === "image", "the picture")
    press(Qt.Key_Delete)
    check(clipboard.found.length === 7 && clipboard.cursor === 4 && clipboard.chosen.kind === "file", "Delete takes it out, the cursor on the one after")
    onDisk(said => !said.includes("p.png") && !said.includes('"image"') && said.includes("just now"), "and its picture is gone from the disk", () => {
      const before = calls().length
      clipboard.moveTo(0)
      press(Qt.Key_Delete)
      waiter.when(() => calls().length > before, "the newest entry taken out", () => {
        check(calls()[before] === "wl-copy --clear", "it is off the clipboard too, or the next paste would still have it")
        clears()
      })
    })
  }

  function clears() {
    const dialog = parts(object => object.asking !== undefined && object.question !== undefined)[0]
    press(Qt.Key_Delete, Qt.ShiftModifier)
    check(dialog.asking, "Shift+Delete asks before it clears all")
    dialog.kept()
    check(!dialog.asking && clipboard.found.length === 6, "No keeps it")
    press(Qt.Key_Delete, Qt.ShiftModifier)
    const before = calls().length
    dialog.confirmed()
    check(!dialog.asking && clipboard.found.length === 0 && clipboard.opened, "Yes empties it")
    onDisk(said => /^\s*\[\]\s+rights/.test(said), "nothing of it is left on the disk", () => {
      check(calls().slice(before).includes("wl-copy --clear"), "nor on the clipboard")
      const words = parts(object => object.text === "What you copy shows up here")[0]
      check(words && words.visible && words.width >= words.implicitWidth, "and the card says what it is for")
      history().add('{"type":"text","text":"after"}')
      onDisk(said => said.includes('"after"') && said.includes("rights 600"), "the next copy is kept again, still for its owner alone", () => {
        console.log("DONE")
        Qt.quit()
      })
    })
  }
}
