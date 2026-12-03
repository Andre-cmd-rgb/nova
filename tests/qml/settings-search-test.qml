// stub: bin/nova-settings nova-settings
// stub: bin/nova-power-profile nova-power-profile
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/settings" as Settings
import "plugins/settings/SettingsSearch.js" as Search
import "plugins/menu/MenuModel.js" as MenuModel

// Settings' search. The index is read from Settings' own QML: a row by its
// label, a section by its title, a row by an option it offers, About's rows
// from their Repeater, nothing of a sheet nor a row that is only a message,
// and every page something; a page
// by its name and by its other words, menu.jsonc's aliases. A page written
// later, as any page is written, is found with no list kept for it. Then
// the window: a key that types starts a search (not while a sheet is up),
// Up, Down and Return go along what it found, Escape clears it and then
// closes; a result opens its page scrolled to the row, lit a moment.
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
    waiter.done = done
    waiter.then = then
    waiter.what = what
    waiter.left = 100
    waiter.start()
  }

  Timer {
    id: waiter
    property var done: null
    property var then: null
    property string what: ""
    property int left: 0
    interval: 50
    repeat: true
    onTriggered: {
      if (done()) {
        stop()
        then()
      } else if (--left <= 0) {
        stop()
        test.check(false, what)
        test.finish()
      }
    }
  }

  Settings.SettingsIndex {
    id: index
    menuFile: Quickshell.env("TEST_PLUGINS") + "/../../default/menu.jsonc"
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

  function indexed() {
    const read = index.get()
    check(index.took > 0, "the pages are read once asked for (" + index.took + " ms, every page)")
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
    check(labels("about").includes("Processor") && labels("about").includes("Kernel"), "About's rows, from the model its Repeater draws")
    same(found("shut down"), ["battery|page|Battery", ">battery|row|Power button|Shut Down"], "a row by an option it offers, which it says under it")
    check(!labels("printers").includes("Driver") && !labels("keyboard").includes("Add"), "nothing of a sheet (Add Printer's Driver)")
    check(!labels("displays").includes("Keep these display settings?") && !labels("printers").includes("No printers"), "nor a question of a moment, nor a row saying there is nothing")
    same(found("volume"), ["sound|page|Sound", ">sound|row|Volume|Output", "sound|row|Volume|Input"], "two rows of one name each say their section")
    same(found("night light"), ["displays|page|Displays", ">displays|row|Night Light", "privacy|page|Privacy", "privacy|row|Night light"],
      "a section and the switch in it of one name: the switch (and Privacy's row for its location)")
    same(found("battery").slice(0, 2), [">battery|page|Battery", "battery|row|Battery health"], "a page's name alone: the page, and only the rows that say it")

    // Pages by their names and their other words.
    for (const [query, page] of [["wifi", "wifi"], ["Wi-Fi", "wifi"], ["internet", "wifi"], ["hidpi", "displays"], ["resolution", "displays"],
      ["dark mode", "appearance"], ["accent", "appearance"], ["lid", "battery"], ["sleep", "battery"], ["keyboard mouse", "keyboard"]])
      check(found(query).some(row => row.replace(/^>/, "").startsWith(page + "|page|")) && best(query).startsWith(page + "|"),
        "\"" + query + "\" finds " + page + " first (" + best(query) + ")")
    same(found("xyzzy"), [], "a search that finds nothing lists nothing")
    same(found("   "), [], "nor does a blank one")
    same(found("volume", test.pages.filter(page => page.id !== "sound")), [], "a page this computer has not got is not searched")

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
  }
  Section {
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
    const pages = Search.index(panel, type => files[type] || "")
    same(Object.keys(pages), ["general", "privacy"], "a page added later is read")
    same(pages.privacy.map(entry => [entry.kind, entry.label, entry.section, entry.words]), [
      ["section", "CAMERA AND MICROPHONE", "", []],
      ["row", "Show when an app uses the camera", "CAMERA AND MICROPHONE", ["A light in the bar"]],
      ["row", "Forget location after", "CAMERA AND MICROPHONE", ["1 Day", "A Week"]],
      ["row", "Location services", "", []]],
      "its view's sections, rows, details and options, and its Repeater's rows; no label worked out, no button outside a row, no sheet, no question, nothing that says there is nothing")
    same(pages.general.map(entry => entry.label), ["Name"], "the switch's default is a page too")
    const catalog = MenuModel.catalogOf(MenuModel.readMenuFile('{ "settings.privacy": { "label": "Privacy", "aliases": ["camera", "tracking"], "action": "nova-settings privacy" }, "settings": { "action": "nova-settings" } }'), new Map())
    const read = { pages: pages, keywords: Search.keywordsOf(catalog), forms: {} }
    const list = [{ id: "general", label: "General", icon: "G" }, { id: "privacy", label: "Privacy", icon: "P" }]
    const rows = query => { const r = Search.find(read, list, query); return r.rows.map((row, i) => (i === r.best ? ">" : "") + row.label) }
    same(rows("tracking"), [">Privacy"], "by its words in the menu")
    same(rows("camera"), [">Privacy", "Camera and microphone", "Show when an app uses the camera"], "and by what it says")
    same(rows("week"), ["Privacy", ">Forget location after"], "an option finds its row")
    same(rows("location"), ["Privacy", "Forget location after", ">Location services"], "what a page has, in its order, the best marked")

    window()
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

  function window() {
    stateFile.setText(JSON.stringify({ lock: { screensaver: 180, seconds: 300, fingerprint: false }, apps: { browser: "chrome", browsers: ["chrome"] } }))
    // A short window, so that a row low on a page is out of sight.
    settings.room = Qt.size(820, 260)
    settings.open(JSON.stringify({ page: "apps" }))
    when(() => settings.loaded, typing, "Settings opens and reads its state")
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
    when(() => lit() !== null && scrolled() === 0, shown, "the row is scrolled to and lit")
  }

  // Settings' window, and the page it shows: what the Loader in its
  // ScrollView holds.
  function floating() {
    for (const part of settings.data) if (part && part.contentItem !== undefined) return part
    return null
  }

  function shownPage() {
    const queue = [floating().contentItem]
    let scroll = null
    while (queue.length && !scroll) {
      const item = queue.shift()
      if (item.availableHeight !== undefined) scroll = item
      for (const child of item.children) queue.push(child)
    }
    for (const item of scroll ? scroll.contentItem.contentItem.children : []) {
      if (item.sourceComponent !== undefined) return item.item
    }
    return null
  }

  // The section Return went to, as the page shows it.
  function target() {
    return Search.targetIn(shownPage(), { kind: "section", label: "LOCK WHEN UNUSED FOR", section: "" })
  }

  // The mark over it, while it shows.
  function lit() {
    const row = target()
    if (!row) return null
    let loader = row
    while (loader && loader.sourceComponent === undefined) loader = loader.parent
    if (!loader) return null
    for (const child of loader.children) {
      if (child.radius !== undefined && child.z === 1 && child.opacity > 0.5) return child
    }
    return null
  }

  // How far the row is out of the page's sight: 0 within it.
  function scrolled() {
    const row = target()
    let view = row
    while (view && view.availableHeight === undefined) view = view.parent
    if (!view) return -1
    const y = row.mapToItem(view, 0, 0).y
    return y < 0 ? -y : Math.max(0, y + row.height - view.height)
  }

  function shown() {
    const row = target()
    const mark = lit()
    const at = row.mapToItem(mark.parent, 0, 0)
    check(mark.x <= at.x && mark.y <= at.y && mark.x + mark.width >= at.x + row.width && mark.y + mark.height >= at.y + row.height,
      "the mark covers the row")
    when(() => !lit(), faded, "the mark fades")
  }

  function faded() {
    check(true, "and fades")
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
