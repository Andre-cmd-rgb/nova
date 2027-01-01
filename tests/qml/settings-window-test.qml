// stub: bin/nova-settings nova-settings
// stub: bin/nova-bar refusing
// stub: bin/nova-power-profile nova-power-profile
// stub: bin/nova-battery nova-battery
// stub: bin/nova-shortcuts nova-shortcuts
// stub: bin/nova-theme backgrounds
// stub: bin/nova-network-status record
// stub: bin/nova-dns record
// stub: bin/nova-apps-job record
// stub: bin/nova-restart-shell record
// warns: NoSuchView
import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import "plugins/settings" as Settings
import "lib"

// Settings' window: the pages this computer has a use for; a page opened
// with what nova-settings says and, the next time, with what it said last;
// a change that fails, said under the section it was made in; what could not
// be read, said on the page; a sheet, which keeps the keys; the search, from any key that types to the row
// it opens, lit; and the displays read again as they change.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  property bool hidden: false
  property var services: ({})

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    console.log((ok ? "ok   " : "FAIL ") + what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  Waiter { id: waiter; seconds: 5 }

  // For its clicks and keys.
  TestCase { id: hand; name: "hand"; when: false }

  FileView { id: stateFile; path: test.home + "/settings-state.json"; printErrors: false; blockWrites: true }
  FileView { id: refusals; path: test.home + "/refusals"; blockWrites: true; printErrors: false }
  FileView { id: jobs; path: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/apps/jobs"; blockWrites: true; printErrors: false }
  FileView { id: stubCalls; path: test.home + "/stub-calls"; blockAllReads: true; printErrors: false }
  FileView { id: reads; path: test.home + "/state-reads"; printErrors: false; blockAllReads: true }

  QtObject { id: hyprland; signal rawEvent(var event) }
  QtObject { id: dictating; property bool downloading: false; property bool running: false }

  Settings.Panel {
    id: settings
    shell: ({ serviceFor: id => test.services[id] || null, hide: id => { test.hidden = true }, appLibrary: null })
  }

  readonly property var whole: ({
    has: { wifi: false, bluetooth: false, battery: false, firmware: false, dictation: false },
    bar: { transparent: true, widgets: [{ id: "nova.cpu", name: "CPU" }], shown: [], hiddenTray: [], hiddenTrayNames: {} },
    lock: { seconds: 300, screenOff: 300, screenOffOnBattery: 60, fingerprint: false },
    apps: { browser: "firefox", browsers: ["firefox"], editor: "", editors: [], terminal: "", terminals: [] },
    about: { version: "2.0.0", computer: "Test" }, displays: { displays: [], pending: null }, nightlight: {}, doNotDisturb: {}
  })

  function all(item, match) {
    let found = match(item) ? [item] : []
    for (const child of item.children) found = found.concat(all(child, match))
    return found
  }

  function window() {
    return settings.data.find(part => part && part.contentItem !== undefined)
  }

  function shown(match) {
    return all(window().contentItem, item => item.visible && match(item))[0] || null
  }

  function row(label) {
    return shown(item => item.settingsRow === true && item.label === label)
  }

  function text(words) {
    return shown(item => String(item.text || "").indexOf(words) >= 0 && item.font !== undefined)
  }

  function readCount() {
    reads.reload()
    return (reads.text() || "").split("\n").filter(Boolean)
  }

  Process {
    running: true
    command: ["mkdir", "-p", Quickshell.env("XDG_RUNTIME_DIR") + "/nova/apps"]
    onExited: test.begin()
  }

  function begin() {
    stateFile.setText(JSON.stringify(whole))
    settings.open(JSON.stringify({ page: "bar" }))
    waiter.when(() => row("Transparent") && settings.pages.every(page => page.id !== "wifi"), "a page opens once it is read", () => {
      const ids = settings.pages.map(page => page.id)
      same([ids.indexOf("bluetooth"), ids.indexOf("battery"), ids.indexOf("power") > 0], [-1, -1, true], "only the pages this computer has a use for")
      same(row("Transparent").checked, true, "with what is set")
      same(readCount().every(line => line === "state has bar"), true, "and only its sections are read")
      const pages = shown(item => item.follow !== undefined)
      same(window().contentItem.height - pages.mapToItem(window().contentItem, 0, pages.height).y, pages.mapToItem(window().contentItem, 0, 0).x,
        "the last page in sight keeps off the window's edge, as from its side")
      again()
    })
  }

  function again() {
    settings.close()
    settings.fitTo(1536, 960)
    settings.open("{}")
    const pages = shown(item => item.follow !== undefined)
    waiter.when(() => pages.height > 0 && pages.count === settings.pages.length, "opened on a laptop's screen", () => {
      // The window here is as high as the test's own screen lets it be.
      const room = settings.fit.height - (window().contentItem.height - pages.height)
      same([pages.contentHeight <= room, settings.fit.height <= 960 - 80], [true, true],
        "every page's name is in sight there (" + pages.contentHeight + " in " + room + ")")
      settings.close()
      settings.fitTo(1280, 680)
      same(settings.fit.height, 600, "and on a small screen the window is no higher than that has room for")
      first()
    })
  }

  function first() {
    settings.open("{}")
    same(settings.page, settings.pages[0].id, "opened with no page, it is at the first")
    settings.open(JSON.stringify({ page: "bar" }))
    same(row("Transparent") !== null, true, "a page read before is there at once")
    places()
  }

  // A page this computer has no use for opens the one in its place.
  function places() {
    const opened = ["battery", "power", "dictation", "nowhere", "notifications"].map(id => {
      settings.open(JSON.stringify({ page: id }))
      return settings.page
    })
    same(opened, ["power", "power", "get-dictation", settings.pages[0].id, "notifications"], "asked for a page that is not for this computer, the one in its place")
    waiter.when(() => row("Notifications are switched off"), "Notifications switched off can be had back there", () => {
      settings.open(JSON.stringify({ page: "wifi" }))
      waiter.when(() => text("Not connected"), "Network without a connection says so", dictation)
    })
  }

  // Dictation offers to install itself, and says how far that is.
  function dictation() {
    jobs.setText(step("failed", "An old one"))
    settings.page = "get-dictation"
    const button = words => shown(item => item.text === words && item.clicked !== undefined)
    waiter.when(() => button("Install…") && view("GetDictationView").passed === 1, "Dictation offers to install itself", () => {
      same(text("An old one"), null, "with no word of a time before")
      hand.mouseClick(button("Install…"))
      waiter.when(() => calls().indexOf("nova-apps-job install nova-dictation Dictation repo nova-dictation") >= 0, "its button does", () => {
        jobs.setText(step("failed", "An old one") + step("running", ""))
        waiter.when(() => button("Installing…") && !button("Installing…").enabled && text("Downloading 45%"), "it says how far it is", () => {
          jobs.setText(step("failed", "An old one") + step("running", "") + step("failed", "It could not be downloaded."))
          waiter.when(() => button("Install…") && text("It could not be downloaded."), "and why it did not work", () => {
            jobs.setText(step("failed", "An old one") + step("running", "") + step("done", ""))
            services = { "nova.dictation": dictating }
            waiter.when(() => settings.page === "dictation" && text("Speech model"), "once it is in, its own page is there", () => {
              same([calls().indexOf("nova-restart-shell"), settings.pages.filter(page => page.label === "Dictation").length], [-1, 1], "the one of it, without a restart")
              services = ({})
              waiter.when(() => button("Install…"), "and taken off again, it can be installed again", () => {
                settings.open(JSON.stringify({ page: "bar" }))
                fails()
              })
            })
          })
        })
      })
    })
  }

  function view(name) {
    return shown(item => item.viewOf !== undefined).viewOf(name)
  }

  function step(state, error) {
    return JSON.stringify({ id: "nova-dictation", state: state, progress: 45, text: "Downloading", error: error }) + "\n"
  }

  function calls() {
    stubCalls.reload()
    return stubCalls.text() || ""
  }

  function fails() {
    refusals.setText("1\n")
    const section = part => { while (part && part.framed === undefined) part = part.parent; return part }
    const said = () => text("That did not work")
    const top = label => row(label).mapToItem(null, 0, 0).y
    waiter.when(() => top("CPU") > top("Transparent"), "its rows one under another", () => {
      hand.mouseClick(row("CPU"))
      same(row("CPU").checked, true, "a click shows the change at once")
      waiter.when(() => row("CPU") && !row("CPU").checked && said() && section(said()) === section(row("CPU"))
        && said().mapToItem(null, 0, 0).y > top("CPU"), "one that fails goes back, and says so under its section", () => {
        const before = readCount().length
        settings.close()
        settings.open(JSON.stringify({ page: "bar" }))
        waiter.when(() => readCount().length > before && row("Transparent"), "opened again", () => {
          same(text("That did not work"), null, "Settings has forgotten it")
          unread()
        })
      })
    })
  }

  function unread() {
    const broken = Object.assign({}, whole)
    delete broken.apps
    stateFile.setText(JSON.stringify(broken))
    settings.page = "apps"
    waiter.when(() => row("Could not read all of this page"), "a page says what it could not read", () => {
      same(row("Web browser") !== null, true, "and shows its rows all the same")
      same(text("That did not work"), null, "and the page left took its failure with it")
      stateFile.setText(JSON.stringify(whole))
      hand.mouseClick(shown(item => item.text === "Try Again" && item.clicked !== undefined))
      waiter.when(() => !row("Could not read all of this page"), "until it can", leaving)
    })
  }

  // Pages in turn, each gone as the next one comes, and one with a part
  // that is not there, which shows the rest.
  function leaving() {
    const page = shown(item => item.viewOf !== undefined)
    const left = ["shortcuts", "lock", "about", "apps"]
    const next = () => {
      if (left.length === 0) return lacking(page)
      const id = left.shift()
      settings.page = id
      waiter.when(() => page.wanted === id && page.views.length === 1 && page.views[0] !== null
        && page.children.filter(child => child.visible && child.height > 0).length === 2, id + " opens, alone under its title",
        () => id === "lock" ? sheet(next) : next())
    }
    next()
  }

  function sheet(next) {
    const change = shown(item => item.text === "Change…" && item.clicked !== undefined)
    change.forceActiveFocus()
    change.clicked()
    const open = shown(item => item.opened === true && item.canceled !== undefined)
    same([settings.press({ key: Qt.Key_T, text: "t", modifiers: Qt.NoModifier }), settings.query], [false, ""], "with a sheet up, no key starts a search")
    const at = () => open.Window.activeFocusItem
    const inside = item => { while (item && item !== open) item = item.parent; return item === open }
    const first = at()
    const tab = left => {
      if (left === 0) return round()
      hand.keyClick(Qt.Key_Tab)
      waiter.when(() => inside(at()), "Tab stays on the sheet", () => tab(left - 1))
    }
    // Three fields and two buttons.
    tab(5)
    function round() {
      same(at() === first, true, "past its last control, Tab is at its first")
      hand.keyClick(Qt.Key_Backtab, Qt.ShiftModifier)
      waiter.when(() => at() && at().text === "Change", "and back from there at its last", () => {
        open.canceled()
        same(change.activeFocus, true, "closed, it gives the keys back to the button")
        waiter.when(() => !open.visible, "and goes", next)
      })
    }
  }

  function lacking(page) {
    settings.allPages = settings.allPages.concat([{ id: "lacking", label: "Lacking", icon: "", group: 9, views: ["NoSuchView", "AboutView"], sections: ["about"], words: [] }])
    settings.page = "lacking"
    waiter.when(() => row("Could not read all of this page") && row("Computer"), "a part that does not open takes no other with it", searching)
  }

  function searching() {
    const keys = shown(item => item.activeFocusOnTab !== undefined && item.placeholderText === "Search").parent
    settings.press({ key: Qt.Key_T, text: "t", modifiers: Qt.NoModifier })
    same(settings.query, "t", "a key that types starts a search")
    settings.query = "lock when unused"
    const best = settings.found.rows[settings.found.best]
    same([best.page, best.label], ["lock", "Lock when unused for"], "it finds a setting")
    keys.picked(best)
    waiter.when(() => settings.page === "lock" && shown(item => item.settingsRow === true && item.found === true), "picked, its page opens with it lit", () => {
      same(settings.press({ key: Qt.Key_Escape, text: "", modifiers: Qt.NoModifier }), true, "Escape")
      same([settings.query, test.hidden], ["", false], "clears the search")
      settings.press({ key: Qt.Key_Escape, text: "", modifiers: Qt.NoModifier })
      same(test.hidden, true, "and then closes Settings")
      absent(keys)
    })
  }

  function absent(keys) {
    const gone = { page: "lock", label: "Unlock with your fingerprint", target: { kind: "row", label: "Unlock with your fingerprint", section: "" } }
    keys.picked(gone)
    waiter.when(() => text("is not here now"), "a row the page does not show is said so", displays)
  }

  function displays() {
    const watch = all(settings, item => item.objectName === "displaysWatch")[0]
    watch.source = hyprland
    settings.page = "displays"
    waiter.when(() => watch.active && readCount().pop() === "state has displays nightlight", "Displays reads the displays", () => {
      const before = readCount().length
      hyprland.rawEvent({ name: "monitoraddedv2", data: "3,DP-5,Lenovo Group Limited L27h-4A" })
      waiter.when(() => readCount().length > before, "and again as one is plugged in", () => {
        const page = shown(item => item.viewOf !== undefined)
        const seen = [true, false].map(locked => {
          services = { "nova.lock": { locked: locked } }
          return [settings.seen, page.seen]
        })
        same(seen, [[false, false], [true, true]], "behind the lock its page knows that nobody sees it")
        settings.close()
        same(watch.active, false, "and not while Settings is closed")
        console.log("DONE")
        Qt.quit()
      })
    })
  }
}
