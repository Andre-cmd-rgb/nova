// stub: bin/nova-settings nova-settings
// stub: bin/nova-power-profile nova-power-profile
// stub: bin/nova-battery nova-battery
// stub: bin/nova-shortcuts nova-shortcuts
// warns: Settings' search could not read the pages, and finds them by their names alone: Error: a reader that fails
import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import "plugins/settings" as Settings
import "plugins/settings/SettingsSearch.js" as Search
import "plugins/menu/MenuModel.js" as MenuModel
import "lib"

// Settings' search. The index is read from Settings' own QML: a row by its
// label, a section by its title, a row by an option it offers, About's rows
// from their Repeater, nothing of a sheet nor a row that is only a message;
// every label and title the pages' files write is found, or left out for a
// reason the reader says. What Settings reads as it runs is that index as
// tools/settings-index wrote it (search-index.json), which is what the
// pages' QML gives now. A page by its name and by its other words,
// menu.jsonc's aliases. A page written later, as any page is written, is
// found with no list kept for it, rows that may not show ranked after those
// that do, and the rows a page's command lists; a command whose answer its
// page has handed over is not run again, and Keyboard Shortcuts hands its
// list over. Pages that cannot be read are still found by their names,
// read once. Then the window: a key that
// types starts a search (not while a sheet is up), Up, Down and Return go
// along what it found, Escape clears it and then closes; a result opens its
// page scrolled to the row, lit a moment (a row of a framed group inside
// its frame, its hairlines hidden), also when the row shows or moves only
// as the page fills in, unless the user scrolls (the wheel, the touchpad):
// then the page stays where they put it. A row the page does not show is
// said so, and revealed should it show while that is said. The window is
// short, so that the page scrolls.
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

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  // Waits for <done> to hold, then calls <then>; fails <what> after 5 s.
  function when(done, then, what) {
    waiter.when(done, what, then)
  }

  Waiter {
    id: waiter
    seconds: 5
  }

  // For the wheel: its helpers only, run by no test runner.
  TestCase {
    id: wheel
    name: "wheel"
    when: false
  }

  Settings.SettingsIndex {
    id: index
    menuFile: Quickshell.env("TEST_PLUGINS") + "/../../default/menu.jsonc"
  }

  // One whose reader fails, and counts its calls.
  Settings.SettingsIndex {
    id: failing
    property int calls: 0
    menuFile: index.menuFile
    reader: function () {
      calls++
      throw new Error("a reader that fails")
    }
  }

  // A page's command that never answers, as a script that has started
  // commands of its own: it writes its pid and theirs to $HOME/<name>.
  function lasting(name) {
    return ["sh", "-c", "sleep 30 & a=$!; sleep 30 & b=$!; echo \"$$ $a $b\" >\"$HOME/" + name + "\"; wait"]
  }

  // One whose page names commands for its rows: one that never answers,
  // then one that does. Its patience is short, but long enough for the
  // first to start its two sleeps and say so on a slow machine.
  Settings.SettingsIndex {
    id: listing
    menuFile: index.menuFile
    patience: 1500
    reader: function () {
      return {
        pages: { apps: [{ kind: "row", label: "Browser", section: "", words: [], conditional: false }] },
        commands: { apps: [test.lasting("hung.pids"), ["sh", "-c", "printf '%s' '{\"shortcuts\":[{\"section\":\"Windows\",\"description\":\"Close window\"}],\"yours\":[{\"description\":\"SSH\"}]}'"]] }
      }
    }
  }

  // One made for a moment, whose page's command is still running as it
  // goes.
  Component {
    id: passing
    Settings.SettingsIndex {
      menuFile: index.menuFile
      reader: function () {
        return { pages: {}, commands: { apps: [test.lasting("passing.pids")] } }
      }
    }
  }

  // A page's command that notes each run of it in $HOME/<name>, and
  // answers with a shortcut.
  function noting(name) {
    return ["sh", "-c", "echo ran >>\"$HOME/" + name + "\"; printf '%s' '" + test.closeWindow + "'"]
  }

  readonly property string closeWindow: '{"shortcuts":[{"section":"Windows","description":"Close window"}]}'

  // One whose page's view hands over its command's answer before it reads.
  Settings.SettingsIndex {
    id: handed
    menuFile: index.menuFile
    reader: function () {
      return { pages: { shortcuts: [] }, commands: { shortcuts: [test.noting("handed.runs")] } }
    }
  }

  // One whose page's view hands it over while it waits behind another.
  Settings.SettingsIndex {
    id: waiting
    menuFile: index.menuFile
    reader: function () {
      return { pages: {}, commands: { apps: [["sh", "-c", "sleep 0.5"]], shortcuts: [test.noting("waiting.runs")] } }
    }
  }

  FileView {
    id: pidFile
    printErrors: false
    blockAllReads: true
  }

  // What $HOME/<name> holds, "" for none.
  function said(name) {
    pidFile.path = test.home + "/" + name
    pidFile.reload()
    return pidFile.text() || ""
  }

  // The pids a command wrote to $HOME/<name>, once it has written all three.
  function pids(name) {
    pidFile.path = test.home + "/" + name
    pidFile.reload()
    const all = pidFile.text().trim()
    return /^[0-9]+ [0-9]+ [0-9]+$/.test(all) ? all : ""
  }

  // Waits for processes to end, as a test waits: looking every 50 ms. One
  // that is a zombie has ended: where nothing reaps (a container with no
  // init) it stays one, and `kill -0` still finds it.
  Process {
    id: gone
    property bool over: false
    onExited: over = true
  }

  // Goes on to <then> once every process <name> lists has ended; fails
  // <what> if one is still running after the wait's 5 s.
  function ended(name, what, then) {
    gone.over = false
    gone.command = ["sh", "-c", "for p in " + pids(name) + "; do while s=$(cat /proc/$p/stat 2>/dev/null) && s=${s##*) } && [ \"${s%% *}\" != Z ]; do sleep 0.05; done; done"]
    gone.running = true
    when(() => gone.over, () => {
      check(true, what)
      then()
    }, what)
  }

  FileView {
    id: stateFile
    path: test.home + "/settings-state.json"
    printErrors: false
    blockWrites: true
  }

  Settings.Panel { id: settings }

  // Every page, as the sidebar offers them before the state is read.
  readonly property var pages: settings.allPages

  // What a search finds: "page|kind|label|hint" a row, the best marked >.
  function found(query, pages) {
    const result = Search.find(index.get(), pages || test.pages, query)
    return result.rows.map((row, i) => (i === result.best ? ">" : "") + row.page + "|" + row.kind + "|" + row.label + (row.hint ? "|" + row.hint : ""))
  }

  function best(query) {
    return found(query).filter(row => row[0] === ">").map(row => row.slice(1))[0] || ""
  }

  Component.onCompleted: Qt.callLater(indexed)

  // The pages as SettingsSearch.index() reads them from their QML now.
  function fromQml() {
    return Search.index(index.text(index.folder + "Panel.qml"), type => /^[A-Z]\w*$/.test(type) ? index.text(index.folder + type + ".qml") : "")
  }

  // Where <built>, read from the QML, and <shipped>, search-index.json,
  // differ: a line each, "" for none.
  function differences(built, shipped) {
    const lines = []
    const ids = Object.keys(built.pages)
    for (const id of Object.keys(shipped.pages || {})) if (ids.indexOf(id) < 0) ids.push(id)
    for (const id of ids) {
      const a = built.pages[id] || []
      const b = (shipped.pages || {})[id] || []
      for (let i = 0; i < Math.max(a.length, b.length); i++) {
        if (JSON.stringify(a[i]) !== JSON.stringify(b[i])) {
          lines.push(id + " #" + i + ": the QML gives " + JSON.stringify(a[i] || null) + ", the file " + JSON.stringify(b[i] || null))
          break
        }
      }
    }
    if (JSON.stringify(built.commands) !== JSON.stringify(shipped.commands)) lines.push("commands: the QML gives " + JSON.stringify(built.commands) + ", the file " + JSON.stringify(shipped.commands))
    return lines.join("; ")
  }

  function indexed() {
    let shipped = {}
    try {
      shipped = JSON.parse(index.text(index.folder + "search-index.json"))
    } catch (notRead) {
      shipped = {}
    }
    same(differences(fromQml(), shipped), "", "search-index.json is what the pages' QML gives (after changing a page, run tools/settings-index)")
    const read = index.get()
    check(index.took > 0, "the pages are read once asked for (" + index.took + " ms, every page)")
    same(index.failure, "", "and read without a failure")
    const ids = test.pages.map(page => page.id)
    same(Object.keys(read.pages), ids, "every page of the sidebar is read, in its order")
    const empty = ids.filter(id => read.pages[id].length === 0)
    same(empty, [], "each says something to find")
    const labels = id => read.pages[id].map(entry => entry.label)

    // Rows by their labels, sections by their titles, wherever they are written.
    same(best("tap to click"), "keyboard|row|Tap to click", "a row in a view's file, by its label")
    same(best("limit charging"), "battery|row|Limit charging", "a row in Panel.qml, by its label")
    same(best("test release"), "updates|row|Test release candidates", "a row by the start of its words")
    same(best("charge limit"), "battery|section|Charge limit", "a section by its title, as a sentence")
    same(best("wi-fi band"), "wifi|section|Wi-Fi band", "a title's word another text writes with capitals keeps them")
    same(best("dns"), "wifi|section|DNS", "and a word of its own in capitals")
    same(best("cloudflare"), "wifi|section|DNS|Cloudflare", "an option from a list the file keeps in a property")
    check(labels("about").includes("Processor") && labels("about").includes("Kernel"), "About's rows, from the model its Repeater draws")
    same(found("shut down"), ["battery|page|Battery", ">battery|row|Power button|Shut Down"], "a row by an option it offers, which it says under it")
    check(!labels("printers").includes("Driver") && !labels("keyboard").includes("Add"), "nothing of a sheet (Add Printer's Driver)")
    check(!labels("displays").includes("Keep these display settings?") && !labels("printers").includes("No printers"), "nor a question of a moment, nor a row saying there is nothing")
    same(found("copy"), [], "nor a button's word")
    same(found("volume"), ["sound|page|Sound", ">sound|row|Volume|Output", "sound|row|Volume|Input"], "two rows of one name each say their section")
    same(found("night light"), ["displays|page|Displays", ">displays|row|Night Light", "privacy|page|Privacy", "privacy|row|Night light"],
      "a section and the switch in it of one name: the switch (and Privacy's row for its location)")
    same(found("battery").slice(0, 2), [">battery|page|Battery", "battery|row|Battery health"], "a page's name alone: the page, and only the rows that say it")
    same([best("window borders"), best("borders")], ["appearance|row|Window borders", "appearance|row|Window borders"], "Appearance's switch for the windows' borders, by its words")

    // Pages by their names and their other words.
    for (const [query, page] of [["wifi", "wifi"], ["Wi-Fi", "wifi"], ["internet", "wifi"], ["hidpi", "displays"], ["resolution", "displays"],
      ["dark mode", "appearance"], ["accent", "appearance"], ["lid", "battery"], ["sleep", "battery"], ["keyboard mouse", "keyboard"]])
      check(found(query).some(row => row.replace(/^>/, "").startsWith(page + "|page|")) && best(query).startsWith(page + "|"),
        "\"" + query + "\" finds " + page + " first (" + best(query) + ")")
    same(found("xyzzy"), [], "a search that finds nothing lists nothing")
    same(found("   "), [], "nor does a blank one")
    same(found("volume", test.pages.filter(page => page.id !== "sound")), [], "a page this computer has not got is not searched")

    covered()
  }

  // Every match of <pattern> (global) in <text>.
  function every(pattern, text) {
    const all = []
    let m
    pattern.lastIndex = 0
    while ((m = pattern.exec(text)) !== null) all.push(m)
    return all
  }

  // Every label and title written as plain text in the files the pages use
  // (Panel.qml's pages, and each Settings file they name, and those name)
  // is found, as a section, a row or a word of one, or is left out for one
  // of the reader's reasons, each time it is written: a text written twice
  // is found, or left out, twice (a page's title is its name in the
  // sidebar). What is left out is pinned: a part of a file the reader lost
  // would be neither, or would be left out as something else.
  function covered() {
    const whole = fromQml()
    const have = new Map()
    const count = text => have.set(text.trim(), (have.get(text.trim()) || 0) + 1)
    test.pages.forEach(page => count(page.label))
    for (const id in whole.pages) for (const entry of whole.pages[id]) [entry.label].concat(entry.words).forEach(count)
    whole.unread.forEach(left => count(left.label))
    const panel = index.text(index.folder + "Panel.qml")
    const texts = new Map([["Panel", panel.slice(panel.indexOf("// ---- pages"))]])
    const queue = ["Panel"]
    while (queue.length) {
      for (const named of every(/\b([A-Z]\w*)\s*\{/g, texts.get(queue.shift()))) {
        const text = texts.has(named[1]) ? null : index.text(index.folder + named[1] + ".qml")
        if (text) {
          texts.set(named[1], text)
          queue.push(named[1])
        }
      }
    }
    const written = new Map()
    let strings = 0
    for (const [file, text] of texts) {
      text.split("\n").forEach((line, n) => {
        for (const said of every(/\b(?:label|title)\s*:\s*"((?:[^"\\]|\\.)*)"/g, line)) {
          const value = JSON.parse("\"" + said[1] + "\"").trim()
          if (!value) continue
          strings++
          written.set(value, (written.get(value) || []).concat([file + ".qml:" + (n + 1)]))
        }
      })
    }
    const lost = []
    for (const [value, places] of written) {
      if ((have.get(value) || 0) < places.length) lost.push(value + " (" + (have.get(value) || 0) + " of " + places.join(", ") + ")")
    }
    check(texts.size > 20 && strings > 100, "the pages' files and what they write are read (" + texts.size + " files, " + strings + " strings)")
    same(lost, [], "every label and title they write is found, or left out for a reason, as often as it is written")
    same(whole.unread.map(left => left.why + ": " + left.label.trim()), [
      "worked out: PASSWORD FOR", "overridden: CUSTOM DNS", "message: Keep these display settings?", "sheet: Add a Layout",
      "message: No printers", "sheet: Name", "sheet: Driver", "no row: Today", "no row: Week", "no row: Today", "no row: Week",
      "message: Not in use", "message: Not in use", "message: Not in use",
      "sheet: Language for Apps", "sheet: Region", "sheet: Time Zone", "sheet: Date", "sheet: Time"],
      "and what is left out is what the pages leave out: a title worked out, one a page sets again, a question, the words for nothing, a sheet's rows, a range's options")

    later()
  }

  // A page another change adds, written as every page is: an entry in
  // allPages, a case in the Loader's switch, a Component, a view of its own.
  // Nothing more is written for the search, but its words in the menu.
  function later() {
    const panel = `Item {
  readonly property var allPages: [
    { id: "general", label: "General", icon: "G" },
    { id: "privacy", label: "Privacy", icon: "P" }
  ]
  Loader {
    sourceComponent: {
      switch (root.page) {
      case "privacy": return privacyPage
      default: return generalPage
      }
    }
  }
  Component { id: generalPage; Page { title: "General"; Line { label: "Name" } } }
  Component {
    id: privacyPage
    Page {
      id: p
      title: "Privacy"
      PrivacyView { width: p.inner }
    }
  }
}`
    const files = {
      PrivacyView: `import QtQuick
// The camera and the microphone.
Column {
  id: root
  readonly property var places: [{ value: "home", label: "At Home" }, { value: "away", label: "Away" }]
  property var searchCommand: ["nova-privacy", "--json"]
  function plain(x) { return /[{]/.test(x) }
  function kind(x) { switch (x) { case /}/.test(x): return typeof /{/ } }
  readonly property var near: x => /[{]/.test(x) + /}/.source.length
  function guard(x) { if (x) /[}]/.test(x); while (x) { x-- } /[}]/.test(x); return x }
  function half(x) { return Math.max(x, 1) / 2 }
  Section {
    title: "CAMERA AND MICROPHONE"
    Toggle {
      label: "Show when an app uses the camera"
      detail: "A light in the bar"
      onClicked: { root.run(["x"], { label: "not a row" }) }
    }
    Line {
      label: "Forget location after"
      ButtonGroup { options: [{ value: "1", label: "1 Day" }, { value: "7", label: "A Week" }] }
    }
    Line {
      label: "Wake on camera"
      visible: root.camera
    }
    Line {
      label: "Wake word"
      ButtonGroup { options: root.places }
    }
  }
  Section {
    visible: root.located
    Repeater {
      model: [{ label: "Location services", on: true }]
      delegate: Toggle { label: modelData.label }
    }
  }
  Line { label: "Label: " + count; Button { text: "Clear History" } }
  Line { label: "Keep these settings?"; Button { text: "Keep" } }
  Line { label: "No cameras"; Button { text: "Add Camera" } }
  SettingsSheet { Line { label: "Sheet row" } }
  AskSheet {}
}`,
      AskSheet: `SettingsSheet { Line { label: "Another sheet's row" } }`,
      SettingsSheet: `FocusScope { property bool opened: false }`
    }
    const whole = Search.index(panel, type => files[type] || "")
    const pages = whole.pages
    same(Object.keys(pages), ["general", "privacy"], "a page added later is read")
    same(pages.privacy.map(entry => [entry.kind, entry.label, entry.section, entry.words, entry.conditional]), [
      ["section", "CAMERA AND MICROPHONE", "", [], false],
      ["row", "Show when an app uses the camera", "CAMERA AND MICROPHONE", ["A light in the bar"], false],
      ["row", "Forget location after", "CAMERA AND MICROPHONE", ["1 Day", "A Week"], false],
      ["row", "Wake on camera", "CAMERA AND MICROPHONE", [], true],
      ["row", "Wake word", "CAMERA AND MICROPHONE", ["At Home", "Away"], false],
      ["row", "Location services", "", [], true]],
      "its view's sections, rows, details and options (from a property too), its Repeater's rows, and which may not show; past regular expressions after return, case, typeof, =>, +, an if's condition and a block, and divisions after brackets; no label worked out, no button, no sheet, no question, nothing that says there is nothing")
    same(whole.unread.map(left => left.why + ": " + left.label), ["script: not a row", "worked out: Label: ", "message: Keep these settings?",
      "message: No cameras", "sheet: Sheet row", "sheet: Another sheet's row"], "what it leaves out, and why")
    same(whole.commands, { privacy: [["nova-privacy", "--json"]] }, "the command a view names for the rows it lists as it runs")
    same(pages.general.map(entry => entry.label), ["Name"], "the switch's default is a page too")
    const looped = Search.index(panel.replace("PrivacyView { width: p.inner }", "Mirror {}"), type => ({
      Mirror: `Column { Mirror {} Glass {} Line { label: "Mirror row" } }`,
      Glass: `Column { Mirror {} Line { label: "Glass row" } }`
    })[type] || "")
    same(looped.pages.privacy.map(entry => entry.label), ["Glass row", "Mirror row"], "a file that uses its own type, or one that uses it back, is read once")
    const inline = Search.index(panel.replace("PrivacyView { width: p.inner }", "Kinds {}"), type => type === "Kinds" ? `Column {
  component Kind: Section {
    Line { label: "Ask first" }
    Line { label: "Not in use" }
  }
  Kind { title: "CAMERA" }
  Kind { title: "MICROPHONE" }
}` : "")
    same(inline.pages.privacy.map(entry => entry.kind + "|" + entry.section + "|" + entry.label), ["section||CAMERA", "row|CAMERA|Ask first", "section||MICROPHONE", "row|MICROPHONE|Ask first"],
      "an inline component is read where it is used, as Privacy's Kind is, and not where it is written")
    same(inline.unread.map(left => left.why + ": " + left.label), ["message: Not in use", "message: Not in use"], "\"Not in use\" says there is nothing")
    same(Search.rowsOf('{"shortcuts":[{"section":"Windows","description":"Close window"},{"section":"Apps","label":"Terminal"}],"yours":[{"description":"SSH"}],"file":"x"}')
      .map(row => [row.label, row.section]), [["Close window", "Windows"], ["Terminal", "Apps"], ["SSH", ""]], "a command's rows: each object with a label or a description, in its section")
    same(Search.rowsOf("not json"), [], "and none from an answer that is not JSON")

    const catalog = MenuModel.catalogOf(MenuModel.readMenuFile('{ "settings.privacy": { "label": "Privacy", "aliases": ["camera", "tracking"], "action": "nova-settings privacy" }, "settings": { "action": "nova-settings" } }'), new Map())
    const read = { pages: pages, keywords: Search.keywordsOf(catalog), forms: {} }
    const list = [{ id: "general", label: "General", icon: "G" }, { id: "privacy", label: "Privacy", icon: "P" }]
    const rows = query => { const r = Search.find(read, list, query); return r.rows.map((row, i) => (i === r.best ? ">" : "") + row.label) }
    same(rows("tracking"), [">Privacy"], "by its words in the menu")
    same(rows("camera"), [">Privacy", "Camera and microphone", "Show when an app uses the camera", "Wake on camera"], "and by what it says")
    same(rows("week"), ["Privacy", ">Forget location after"], "an option finds its row")
    same(rows("home"), ["Privacy", ">Wake word"], "an option from a property too")
    same(rows("wake"), ["Privacy", "Wake on camera", ">Wake word"], "a row the page may not show comes after one it shows, though first on the page")
    same(rows("location"), ["Privacy", "Forget location after", ">Location services"], "what a page has, in its order, the best marked")

    unreadable()
  }

  // A reader that fails: the pages are found by their names and their
  // menu words alone, it says so once, and it is not tried again.
  function unreadable() {
    const read = failing.get()
    same(Object.keys(read.pages), [], "pages that cannot be read give no rows")
    check(failing.failure.indexOf("a reader that fails") >= 0, "and the failure is kept")
    const result = Search.find(failing.get(), test.pages, "internet")
    same(result.rows.map(row => row.label), ["Wi-Fi"], "the pages are still found by their names and other words")
    same(failing.calls, 1, "the reader is tried once, not at every key")
    listing.get()
    when(() => listing.read.pages.apps.length > 1, listed, "a page's command answers")
  }

  function listed() {
    same(listing.read.pages.apps.map(entry => entry.label + "|" + entry.section), ["Browser|", "Close window|Windows", "SSH|"],
      "its rows are added to its page, once one before it that never answers is stopped")
    same(Search.find(listing.read, test.pages, "close window").rows.map(row => row.label), ["Default Apps", "Close window"], "and found")
    check(pids("hung.pids") !== "", "the one stopped had started commands of its own")
    ended("hung.pids", "the one stopped is stopped with the commands it started", unloading)
  }

  function unloading() {
    const once = passing.createObject(test)
    once.get()
    when(() => pids("passing.pids") !== "", () => {
      once.destroy()
      ended("passing.pids", "a page's command still running as Settings unloads is stopped, with the commands it started", handedFirst)
    }, "a page's command runs")
  }

  // The answer a page's view handed over before the search read: its rows
  // are there at once, and its command is not run.
  function handedFirst() {
    handed.told(test.noting("handed.runs"), test.closeWindow)
    const read = handed.get()
    same(read.pages.shortcuts.map(entry => entry.label + "|" + entry.section), ["Close window|Windows"],
      "the rows of an answer a page's view handed over are there as the search reads")
    waiter.stays(() => said("handed.runs") === "", "and its command is not run again", handedWaiting)
  }

  // Handed over while it waits behind another command: taken at once, and
  // not run once that one is done.
  function handedWaiting() {
    const read = waiting.get()
    same(read.pages.shortcuts, undefined, "a command that waits behind another has no rows yet")
    waiting.told(test.noting("waiting.runs"), test.closeWindow)
    same((read.pages.shortcuts || []).map(entry => entry.label), ["Close window"], "its page's view's answer is taken at once")
    when(() => !waiting.lister.running && waiting.asking.length === 0, () => {
      waiter.stays(() => said("waiting.runs") === "", "and it is not run once the one before it is done", shortcutsHanded)
    }, "the command before it is done")
  }

  // Settings' search, in the window.
  function searchOf(panel) {
    for (const part of panel.data) if (part && typeof part.told === "function") return part
    return null
  }

  // Keyboard Shortcuts' view, on the page shown.
  function shortcutsView() {
    const queue = shownPage() ? [shownPage()] : []
    while (queue.length) {
      const item = queue.shift()
      if (item.searchCommand !== undefined && item.listing !== undefined) return item
      for (const child of item.children) queue.push(child)
    }
    return null
  }

  // Keyboard Shortcuts hands the list it reads to the search, which finds
  // its rows there.
  function shortcutsHanded() {
    stateFile.setText(state(0))
    settings.open(JSON.stringify({ page: "shortcuts" }))
    when(() => shortcutsView() !== null && shortcutsView().loaded, () => {
      check(searchOf(settings).answers[JSON.stringify(["nova-shortcuts", "--json"])] !== undefined, "Keyboard Shortcuts hands the list it read to the search")
      settings.query = "close window"
      when(() => settings.found.rows.some(row => row.label === "Close window"), () => {
        check(true, "which finds a shortcut by what it does")
        settings.query = ""
        window()
      }, "the search finds a shortcut")
    }, "Keyboard Shortcuts reads its list")
  }

  // ------------------------------------------------------------ the window

  function press(key, text, modifiers) {
    return settings.press({ key: key, text: text || "", modifiers: modifiers || Qt.NoModifier })
  }

  function field(key) {
    return settings.searchKey({ key: key, text: "", modifiers: Qt.NoModifier })
  }

  function type(words) {
    for (const c of words) press(c === " " ? Qt.Key_Space : Qt.Key_A + c.toUpperCase().charCodeAt(0) - 65, c)
  }

  // The state Settings reads, with the battery's point it runs out at, and
  // its charge limit (none: no CHARGE LIMIT section).
  function state(empty, limit) {
    return JSON.stringify({
      lock: { seconds: 300, fingerprint: false },
      apps: { browser: "chrome", browsers: ["chrome"] },
      battery: { present: true, health: 90, empty: { percent: empty }, lid: "sleep", button: "menu", limit: limit || null }
    })
  }

  // The state changed as Settings would change it: written, and run.
  function change(empty, limit) {
    stateFile.setText(state(empty, limit))
    settings.run(["true"], { "battery.empty": { percent: empty }, "battery.limit": limit || null })
  }

  // A limit that charges to a point (Stop charging at shows while it is
  // on), and one that is off.
  readonly property var limitOn: ({ kind: "threshold", on: true })
  readonly property var limitOff: ({ kind: "threshold", on: false })

  function window() {
    stateFile.setText(state(0))
    settings.open(JSON.stringify({ page: "apps" }))
    shorten()
    when(() => settings.loaded, typing, "Settings opens and reads its state")
  }

  // A short window, so that a row low on a page is out of sight: the
  // offscreen window keeps its size whatever its room, and its content is
  // made short instead.
  function shorten() {
    floating().contentItem.height = 300
  }

  function typing() {
    check(!press(Qt.Key_Space, " "), "a space types no search")
    type("unused")
    same(settings.query, "unused", "a key that types starts a search")
    same(settings.found.rows.map(row => row.label), ["Lock Screen", "Lock when unused for"], "it lists the page, then what was found on it")
    same(settings.cursor, 1, "the cursor is on the best")
    check(field(Qt.Key_Up) && settings.cursor === 0, "Up moves it up")
    field(Qt.Key_Up)
    same(settings.cursor, 0, "and no further than the first")
    field(Qt.Key_Down)
    field(Qt.Key_Down)
    same(settings.cursor, 1, "Down moves it down, and no further than the last")
    check(press(Qt.Key_F, "\u0006", Qt.ControlModifier), "Ctrl+F is taken, for the search")
    check(field(Qt.Key_Return), "Return picks the row under the cursor")
    same(settings.page, "lock", "and opens its page")
    same(settings.query, "unused", "the search stays, to pick another")
    aim = { kind: "section", label: "LOCK WHEN UNUSED FOR", section: "" }
    when(() => covers() && scrolled() === 0, shown, "the row is scrolled to and lit")
  }

  // Settings' window; its page's ScrollView, the Flickable in it, and the
  // Loader there, which holds the page shown.
  function floating() {
    for (const part of settings.data) if (part && part.contentItem !== undefined) return part
    return null
  }

  function view() {
    const queue = [floating().contentItem]
    while (queue.length) {
      const item = queue.shift()
      if (item.availableHeight !== undefined) return item
      for (const child of item.children) queue.push(child)
    }
    return null
  }

  function flick() {
    return view().contentItem
  }

  function loader() {
    for (const item of flick().contentItem.children) if (item.sourceComponent !== undefined) return item
    return null
  }

  function shownPage() {
    return loader() ? loader().item : null
  }

  // The touchpad's scrolling of the page (TouchpadScroll), in the Loader.
  function touchpad() {
    for (const item of loader().children) if (typeof item.take === "function") return item
    return null
  }

  // What a pick went to, as the page shows it.
  property var aim: null

  function target() {
    return Search.targetIn(shownPage(), aim)
  }

  // The mark: under the page, in its Loader, or in the row it lights; and
  // that while it is lit.
  function markItem() {
    const queue = [loader()]
    while (queue.length) {
      const item = queue.shift()
      if (item.objectName === "searchMark") return item
      for (const child of item.children) queue.push(child)
    }
    return null
  }

  function lit() {
    const mark = markItem()
    return mark && mark.opacity > 0.5 ? mark : null
  }

  // Whether <mark> is on <row> as it is now: inside it, lighting it as a
  // row of a framed group, or under the page round it.
  function on(row, mark) {
    if (!row || !mark || !mark.parent) return false
    if (mark.parent === row)
      return mark.x >= 0 && mark.y >= 0 && mark.x + mark.width <= row.width && mark.y + mark.height <= row.height && mark.width > row.width / 2 && mark.height > row.height / 2
    const at = row.mapToItem(mark.parent, 0, 0)
    return mark.x <= at.x && mark.y <= at.y && mark.x + mark.width >= at.x + row.width && mark.y + mark.height >= at.y + row.height
  }

  // Whether the mark is lit, and on the row as it is now.
  function covers() {
    return on(target(), lit())
  }

  // How far the row is out of the page's sight: 0 within it.
  function scrolled() {
    const row = target()
    if (!row) return -1
    const y = row.mapToItem(view(), 0, 0).y
    return y < 0 ? -y : Math.max(0, y + row.height - view().height)
  }

  // The framed group a row is in: the BorderSurface round its Section's rows.
  function groupOf(row) {
    for (let item = row.parent; item; item = item.parent) if (item.inset !== undefined && item.frame !== undefined) return item
    return null
  }

  // Where a row is on its page.
  function placeOf(row) {
    return row ? row.mapToItem(shownPage(), 0, 0).y : -1
  }

  function shown() {
    check(true, "the mark covers the row")
    when(() => !lit() && settings.revealing === null, faded, "the mark fades")
  }

  // A row the page shows only once what it reads says so: picked while it
  // is not there, it is scrolled to and lit as it comes.
  function faded() {
    check(true, "and fades")
    settings.query = "runs out"
    same(settings.found.rows.map(row => row.label), ["Battery", "Runs out early"], "a row the page may not show is found")
    field(Qt.Key_Return)
    aim = { kind: "row", label: "Runs out early", section: "HEALTH" }
    check(target() === null, "picked while the page does not show it")
    change(8)
    when(() => covers() && scrolled() === 0, late, "the row is scrolled to and lit as it shows")
  }

  // A row that moves as the page fills in above it: the mark moves with it.
  function late() {
    check(true, "the row is scrolled to and lit as it shows")
    when(() => !lit() && settings.revealing === null, moving, "the mark fades again")
  }

  function moving() {
    stateFile.setText(state(0))
    settings.open(JSON.stringify({ page: "apps" }))
    shorten()
    when(() => settings.loaded && settings.page === "apps", movingOpened, "Settings opens again")
  }

  function movingOpened() {
    settings.query = "power button"
    const at = settings.found.rows.findIndex(row => row.label === "Power button")
    settings.pick(at)
    aim = { kind: "row", label: "Power button", section: "LID AND POWER BUTTON" }
    when(() => covers() && scrolled() === 0, moved, "the row is scrolled to and lit")
  }

  function moved() {
    check(flick().contentY > 0 && view().height <= 300, "the page is scrolled to it, the window being short (" + Math.round(view().height) + " px)")
    const before = target().mapToItem(shownPage(), 0, 0).y
    change(8)
    when(() => target() && target().mapToItem(shownPage(), 0, 0).y > before && covers() && scrolled() === 0, followed,
      "a row shown above it moves it, and the mark and the page follow")
  }

  // A row of a framed group is lit inside its frame, as Printers' chosen
  // one is: in the row, the hairlines next to it hidden (its found); unlit as
  // the light fades.
  function followed() {
    check(true, "a row shown above it moves it, and the mark and the page follow")
    const row = target()
    const mark = lit()
    const group = groupOf(row)
    check(mark.parent === row && row.found === true, "a row of a framed group is lit in the row, the hairlines next to it hidden")
    const at = mark.mapToItem(group, 0, 0)
    check(group.parent.framed === true && at.x >= group.edge.left && at.y >= group.edge.top
      && at.x + mark.width <= group.width - group.edge.right && at.y + mark.height <= group.height - group.edge.bottom,
      "within its group's frame (" + [at.x, at.y, mark.width, mark.height].map(Math.round) + " in " + [group.width, group.height].map(Math.round) + ")")
    litRow = row
    when(() => !lit() && settings.revealing === null && litRow.found === false, wheeled, "and unlit as the light fades")
  }

  property Item litRow: null
  property real userY: 0
  property real rowY: 0

  // The wheel, while the page is revealed: the page is the user's, and
  // stays where the wheel put it as the page fills in above the row; the
  // light stays on the row.
  function wheeled() {
    check(true, "and unlit as the light fades")
    settings.pick(settings.found.rows.findIndex(row => row.label === "Power button"))
    when(() => covers() && scrolled() === 0 && flick().contentY > 0, () => {
      userY = flick().contentY
      // At the page's left edge, clear of a control that takes the wheel.
      wheel.mouseWheel(view(), 4, view().height / 2, 0, 120)
      when(() => !flick().moving && flick().contentY < userY - 1, () => {
        userY = flick().contentY
        rowY = placeOf(target())
        change(8, limitOff)
        when(() => placeOf(target()) > rowY, () => {
          waiter.stays(() => Math.abs(flick().contentY - userY) < 1 && on(target(), markItem()), "a wheel's scroll keeps the page where it put it as a row shows above, and the light on the row", swiped)
        }, "a row shows above it")
      }, "the wheel scrolls the page")
    }, "the row is scrolled to and lit")
  }

  // The touchpad while the reveal itself is scrolling the page, its first
  // moment: the page is the user's from then on too, where the scroll the
  // reveal began would have taken it from them.
  function swiped() {
    when(() => settings.revealing === null, () => {
      flick().contentY = 0
      settings.pick(settings.found.rows.findIndex(row => row.label === "Power button"))
      const pad = touchpad()
      const now = Date.now()
      pad.take(0, 0, Qt.ScrollBegin, now)
      pad.take(0, -10, Qt.ScrollUpdate, now)
      pad.take(0, 0, Qt.ScrollEnd, now + 500)
      userY = flick().contentY
      check(userY > 0, "the touchpad scrolls the page as the reveal starts to")
      waiter.stays(() => Math.abs(flick().contentY - userY) < 1, "and the page stays where the touchpad put it", barred)
    }, "the reveal before is over")
  }

  // The page's scroll bar.
  function scrollBar() {
    for (const item of view().children) if (item.orientation === Qt.Vertical && item.pressed !== undefined && item.position !== undefined) return item
    return null
  }

  // The scroll bar pressed as the reveal starts to scroll the page, before
  // it moves: the page is the user's, and stays at the top.
  function barred() {
    when(() => settings.revealing === null, () => {
      flick().contentY = 0
      settings.pick(settings.found.rows.findIndex(row => row.label === "Power button"))
      const bar = scrollBar()
      check(bar !== null && bar.visible && settings.revealing.steering, "the page has a scroll bar, and the reveal is scrolling it")
      wheel.mousePress(bar, bar.width / 2, 2)
      wheel.mouseRelease(bar, bar.width / 2, 2)
      userY = flick().contentY
      waiter.stays(() => Math.abs(flick().contentY - userY) < 1, "the scroll bar pressed while the reveal scrolls keeps the page where it is", touched)
    }, "the reveal before is over")
  }

  // A row this computer does not show now: picked, the page says so. The
  // touchpad scrolls the page while it says so, then the row shows: the
  // saying goes, and the row is lit where it is, the page where the user
  // put it.
  function touched() {
    change(8, null)
    settings.query = "stop charging"
    field(Qt.Key_Return)
    same(settings.page, "battery", "a row the page does not show opens its page")
    aim = { kind: "row", label: "Stop charging at", section: "CHARGE LIMIT" }
    when(() => settings.searchNote !== "", () => {
      same(settings.searchNote, "“Stop charging at” is not shown now: it shows only when it applies.", "and says the row is not shown now")
      const pad = touchpad()
      const from = flick().contentY
      const now = Date.now()
      pad.take(0, 0, Qt.ScrollBegin, now)
      pad.take(0, from > 40 ? 40 : -40, Qt.ScrollUpdate, now)
      pad.take(0, 0, Qt.ScrollEnd, now + 500)
      userY = flick().contentY
      check(Math.abs(userY - from) >= 1, "the touchpad scrolls the page")
      change(8, limitOn)
      when(() => covers() && settings.searchNote === "", () => {
        waiter.stays(() => Math.abs(flick().contentY - userY) < 1 && settings.searchNote === "", "the row shows: the saying goes, the row is lit, and the page stays where the touchpad put it", shows)
      }, "the row shows, and is lit")
    }, "and says the row is not shown")
  }

  // Again, nobody scrolling: the row that shows once the page has said it
  // does not is scrolled to and lit.
  function shows() {
    change(8, null)
    // From the top, so that the row, low on the page, is out of sight.
    flick().contentY = 0
    settings.pick(settings.found.rows.findIndex(row => row.label === "Stop charging at"))
    when(() => settings.searchNote !== "", () => {
      change(8, limitOn)
      when(() => covers() && scrolled() === 0 && settings.searchNote === "", noted, "a row that shows after the page said it does not is scrolled to and lit, and the saying goes")
    }, "the page says the row is not shown")
  }

  function noted() {
    check(true, "a row that shows after the page said it does not is scrolled to and lit, and the saying goes")
    change(8, null)
    settings.pick(settings.found.rows.findIndex(row => row.label === "Stop charging at"))
    when(() => settings.searchNote !== "", () => {
      settings.page = "lock"
      same(settings.searchNote, "", "the saying goes once another page is opened")
      sheets()
    }, "the page says the row is not shown")
  }

  function sheets() {
    // A sheet over the window has the keys.
    settings.query = ""
    settings.open(JSON.stringify({ page: "lock", sheet: "password" }))
    when(() => settings.sheetUp(), sheet, "the password's sheet opens")
  }

  function sheet() {
    check(!press(Qt.Key_A, "a"), "with a sheet up, a key that types is the sheet's")
    same(settings.query, "", "and starts no search")
    settings.open(JSON.stringify({ page: "apps" }))
    check(!settings.sheetUp(), "opened again, no sheet")
    type("zzz")
    same(settings.found.rows, [], "a search that finds nothing")
    check(press(Qt.Key_Escape), "Escape is taken")
    same(settings.query, "", "and clears the search")
    press(Qt.Key_Escape)
    when(() => !floating().visible, closed, "a second Escape closes Settings")
  }

  function closed() {
    check(true, "a second Escape closes Settings")
    finish()
  }
}
