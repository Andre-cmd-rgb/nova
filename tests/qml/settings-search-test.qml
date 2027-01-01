// stub: bin/nova-shortcuts nova-shortcuts
import QtQuick
import Quickshell
import "plugins/settings" as Settings
import "plugins/settings/SettingsSearch.js" as Search
import "lib"

// Settings' search: what it reads from a view's QML (a made-up one, with
// what a real one may hold), what it finds on Settings' own pages, and in
// what order it lists it.
ShellRoot {
  id: test

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    console.log((ok ? "ok   " : "FAIL ") + what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  Waiter { id: waiter; seconds: 5 }

  Settings.SettingsIndex { id: index }

  // A search's rows, the one Return opens marked.
  function found(read, pages, query) {
    const answer = Search.find(read, pages, query)
    return answer.rows.map((row, i) => (i === answer.best ? ">" : "") + row.label + (row.hint ? " (" + row.hint + ")" : ""))
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(madeUp)

  function madeUp() {
    const files = {
      PrivacyView: `import QtQuick
// The camera and the microphone. Line { label: "A comment's" }
Column {
  id: root
  readonly property var places: [{ value: "home", label: "At Home" }, { value: "away", label: "Away" }]
  property var searchCommand: ["nova-privacy", "--json"]
  property string word: root.one
    ? "label: " : "{"
  signal changed(string label)
  function plain(x) { return /[{"]/.test(x) ? half(x) / 2 : { label: "not a row" } }
  function half(x) { return Math.max(x, 1) / 2 }
  Section {
    title: "CAMERA AND MICROPHONE"
    Toggle {
      width: parent.width; label: "Show when an app uses the camera"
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
      ButtonGroup { options: root.places; onChanged: value => root.run([value]) }
    }
  }
  Kind { title: "SCREEN" }
  Line { label: "Label: " + count; Button { text: "Clear History" } }
  Line { label: "Keep these settings?" }
  Line { label: "No cameras" }
  SettingsSheet { Line { label: "A sheet's row" } }
  AskSheet {}
  PrivacyView {}
  component Kind: Section { Line { label: "Ask first" } }
}`,
      AskSheet: `SettingsSheet { Line { label: "Another sheet's row" } }`
    }
    const pages = [{ id: "privacy", label: "Privacy", icon: "P", views: ["PrivacyView"], words: ["tracking"] },
      { id: "sound", label: "Sound", icon: "S", views: [], words: [] }]
    const read = Search.index(pages, type => files[type] || "")
    const once = read.pages.privacy.slice(0, 7)
    same(once.map(entry => [entry.kind, entry.label, entry.section, entry.words, entry.conditional]), [
      ["section", "CAMERA AND MICROPHONE", "", [], false],
      ["row", "Show when an app uses the camera", "CAMERA AND MICROPHONE", ["A light in the bar"], false],
      ["row", "Forget location after", "CAMERA AND MICROPHONE", ["1 Day", "A Week"], false],
      ["row", "Wake on camera", "CAMERA AND MICROPHONE", [], true],
      ["row", "Wake word", "CAMERA AND MICROPHONE", ["At Home", "Away"], false],
      ["section", "SCREEN", "", [], false],
      ["row", "Ask first", "SCREEN", [], false]],
      "a view's sections, rows, details and options; no comment, script, label worked out, question, nothing nor sheet")
    same(read.commands.privacy[0], ["nova-privacy", "--json"], "and the command that lists the rest")
    same(Search.rowsOf('{"shortcuts":[{"section":"Windows","description":"Close window"}],"yours":[{"description":"SSH"}],"file":"x"}')
      .map(row => [row.label, row.section]), [["Close window", "Windows"], ["SSH", ""]], "whose answer's labels and descriptions are rows")
    same(Search.rowsOf("not json"), [], "and none of one that is no JSON")

    const named = Search.index([Object.assign({}, pages[0], { also: { "Camera and microphone": ["webcam"] } })], type => files[type] || "")
    same(found({ pages: { privacy: named.pages.privacy.slice(0, 7), sound: [] }, forms: {} }, pages, "webcam"), ["Privacy", ">Camera and microphone (webcam)"], "what else a section is called finds it, and is said")
    const list = { pages: { privacy: once, sound: [] }, forms: {} }
    same(found(list, pages, "tracking"), [">Privacy"], "a page by its other words")
    same(found(list, pages, "camera"), ["Privacy", ">Camera and microphone", "Show when an app uses the camera", "Wake on camera"], "what it says, a title as a sentence")
    same(found(list, pages, "week"), ["Privacy", ">Forget location after (A Week)"], "an option finds its row, which says so")
    same(found(list, pages, "wake"), ["Privacy", "Wake on camera", ">Wake word"], "a row that may not show now comes after one that does")
    same(found(list, pages, "sound"), [">Sound"], "a page by its name")
    const many = Array.from("qwertyuiopasdfghjklz").map(id => ({ id: id, label: id, icon: "", views: [], words: ["same"] }))
    same(Search.find({ pages: {}, forms: {} }, many, "same").rows.map(row => row.page).join(""), "qwertyuiopasdfghjklz", "pages as good in the sidebar's order")
    same([found(list, pages, "xyzzy"), found(list, pages, "  ")], [[], []], "nothing for nothing")
    real()
  }

  // Settings' own pages.
  function real() {
    index.pages = JSON.parse(index.text("pages.json"))
    const read = index.get()
    for (const page of index.pages) console.log("read " + page.id + ": " + read.pages[page.id].map(entry => entry.label).join(", "))
    // DictationView.qml is there with its package alone.
    const there = page => page.views.some(name => index.text(name + ".qml") !== "")
    const stray = page => Object.keys(page.also || {}).filter(label => !read.pages[page.id].some(entry => entry.also && entry.label.toLowerCase() === label.toLowerCase()))
    same(index.pages.filter(page => stray(page).length > 0).map(page => page.id + ": " + stray(page).join(", ")), [], "what pages.json has another name for is on its page")
    same(index.pages.filter(page => there(page) && read.pages[page.id].length === 0).map(page => page.id), [], "every page says something to find")
    const first = query => {
      const answer = Search.find(read, index.pages, query)
      const row = answer.rows[answer.best]
      return row ? row.page + ": " + row.label : ""
    }
    for (const [query, want] of [["wifi", "wifi: Wi-Fi"], ["window borders", "appearance: Window borders"], ["text size", "appearance: Text size"],
      ["transparent", "bar: Transparent"], ["password", "lock: Password"], ["web browser", "apps: Web browser"], ["kernel", "about: Kernel"],
      ["night light", "displays: Night Light"], ["tap to click", "keyboard: Tap to click"], ["dark mode", "appearance: Appearance"],
      ["wallpaper", "appearance: Background"], ["wallp", "appearance: Background"], ["change the wallpaper", "appearance: Background"], ["desktop background", "appearance: Background"],
      ["font size", "appearance: Text size"], ["bigger text", "appearance: Text size"], ["animations", "appearance: Reduce motion"],
      ["taskbar", "bar: Menu Bar"], ["transparency", "bar: Transparent"], ["system tray", "bar: Tray icons"], ["cpu", "bar: In the bar"],
      ["resolution", "displays: Resolution"], ["beamer", "displays: Displays"], ["hertz", "displays: Refresh rate"], ["mirror", "displays: Use as"], ["zoom", "displays: Scale"], ["blue light", "displays: Night Light"],
      ["volume", "sound: Volume"], ["headset", "sound: Output"], ["microphone", "sound: Input"], ["mute", "sound: Sound"], ["do not disturb", "notifications: Do Not Disturb"],
      ["mouse speed", "keyboard: Speed"], ["scroll direction", "keyboard: Natural scrolling"], ["keyboard language", "keyboard: Keyboard layouts"], ["printer", "printers: Printers"],
      ["change password", "lock: Password"], ["screensaver", "lock: Lock when unused for"], ["screen off", "lock: When locked, turn off the screen after"], ["fingerprint", "lock: Fingerprint"],
      ["default browser", "apps: Web browser"], ["console", "apps: Terminal"], ["country", "language: Region"], ["24h", "date-time: 24-hour time"], ["summer time", "date-time: Time zone"],
      ["bios", "updates: Firmware"], ["ram", "about: Memory"], ["memory", "about: Memory"], ["disk space", "about: Storage"], ["graphic card", "about: Graphics"], ["computer name", "about: Name"], ["energy saving", "battery: Battery"]])
      same(first(query), want, "\"" + query + "\"")
    waiter.when(() => first("close window") !== "", "the shortcuts are found once their command answers", () => {
      same(first("close window"), "shortcuts: Close window", "\"close window\"")
      console.log("DONE")
      Qt.quit()
    })
  }
}
