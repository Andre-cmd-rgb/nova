// stub: bin/nova-apps-catalog apps
// stub: bin/nova-apps-installed apps
// stub: bin/nova-apps-refresh apps
// stub: bin/nova-apps-behind apps
// stub: bin/nova-apps-autoupdate apps
// stub: bin/nova-apps-shots apps
// stub: bin/nova-apps-install nova-apps-install
// stub: bin/nova-update-run record
// stub: bin/systemctl systemctl
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/store" as Store

// The App Center's Updates with its helpers stubbed (stubs/apps): the apps
// behind, by name with both versions, and their count in the sidebar, what
// was found of Chrome and VS Code told to the bar's badge; Update for one,
// how far it is while the others wait, Stop, and the list read again once
// it is done; Update All; an app Flathub could not update, with why; a held
// recipe read and built at the commit read; nothing to start while Nova's
// own update runs; Check Again, and the list asked anew after a run; the
// setting that updates Flathub's apps by themselves. Then Chrome after an
// install that could not build it: no Get while the system is to install it
// once online, Install Again once that gave up.
ShellRoot {
  id: test

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  // What the App Center told the bar's update badge, each time.
  property var told: []
  property QtObject badge: QtObject {
    function heardApps(packages) { test.told = test.told.concat([packages.join(" ")]) }
  }
  property QtObject fakeShell: QtObject {
    function serviceFor(id) { return id === "nova.system-update" ? test.badge : null }
  }

  Store.Panel {
    id: store
    shell: test.fakeShell
  }

  function window() {
    for (var i = 0; i < store.data.length; i++)
      if (store.data[i] && store.data[i].contentItem !== undefined) return store.data[i]
    return null
  }

  function all(ok) {
    var found = []
    function walk(item) {
      if (!item) return
      if (ok(item)) found.push(item)
      for (var i = 0; i < item.children.length; i++) walk(item.children[i])
    }
    walk(window().contentItem)
    return found
  }

  function shown(item) {
    for (var i = item; i; i = i.parent)
      if (!i.visible) return false
    return true
  }

  // The shown button with these words in <within> (the window), or null.
  function button(text, within) {
    var list = all(function (i) { return i.text === text && i.clicked !== undefined && i.iconText !== undefined && shown(i) })
    if (within) list = list.filter(function (b) { for (var i = b; i; i = i.parent) if (i === within) return true; return false })
    return list.length > 0 ? list[0] : null
  }

  function note(text) {
    return all(function (i) { return i.text === text && i.clicked === undefined && shown(i) }).length > 0
  }

  // The Updates page's rows, by key.
  function rows() {
    return all(function (i) { return i.modelData !== undefined && i.modelData !== null && i.modelData.key !== undefined && i.st !== undefined && shown(i) })
  }

  function row(key) {
    return rows().filter(function (r) { return r.modelData.key === key })[0] || null
  }

  function updatesPage() {
    var list = all(function (i) { return i.recipe !== undefined && i.novaBusy !== undefined })
    return list.length > 0 ? list[0] : null
  }

  // The switch row of Updates' setting (Ui/Toggle).
  function autoSwitch() {
    var list = all(function (i) { return i.label === "Update Flathub apps automatically" && i.clicked !== undefined && i.checked !== undefined && shown(i) })
    return list.length > 0 ? list[0] : null
  }

  function count(line) {
    calls.reload()
    return String(calls.text()).split("\n").filter(function (l) { return l === line }).length
  }

  property int refreshes: 0

  function sidebarCount() {
    var list = all(function (i) { return i.number !== undefined && shown(i) })
    return list.length > 0 ? list[0].number : 0
  }

  readonly property string home: Quickshell.env("HOME")
  readonly property string runDir: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/update"

  FileView {
    id: calls
    path: test.home + "/stub-calls"
    printErrors: false
    blockAllReads: true
  }

  function called(line) {
    calls.reload()
    return String(calls.text()).split("\n").indexOf(line) >= 0
  }

  function write(path, value) {
    writer.command = ["sh", "-c", "mkdir -p \"${1%/*}\" && printf '%s\\n' \"$2\" >\"$1.part\" && mv -f \"$1.part\" \"$1\"", "sh", path, typeof value === "string" ? value : JSON.stringify(value)]
    writer.running = true
  }

  Process { id: writer }

  readonly property var chrome: ({ kind: "nova", package: "google-chrome", version: "141.0-1", newer: "142.0-1" })
  readonly property var gimp: ({ kind: "flathub", app: "org.gimp.GIMP", name: "GIMP", installation: "user", version: "3.0.4", newer: "3.0.6" })
  readonly property var tool: ({ kind: "flathub", app: "org.example.Tool", name: "Tool", installation: "system", version: "1.0", newer: "1.1" })
  readonly property string commit: "676f6f67" + "0".repeat(32)

  property var steps: []
  property int tries: 0

  property bool finished: false

  // The steps' clock. A QML Timer runs on Qt's animation clock, as a pause:
  // one stopped and started again at every step let that clock run dry
  // between steps, and the clock's stop, queued then, could come after a
  // Timer started again had paused it ("QUnifiedTimer::stopAnimationDriver:
  // driver is not running", in about one run of five after store-test).
  // Repeating from the first step to Qt.quit(), it never runs dry.
  Timer {
    id: next
    interval: 50
    repeat: true
    onTriggered: {
      if (test.finished) return
      if (test.steps.length === 0) {
        test.finished = true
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
    }
  }

  Component.onCompleted: {
    write(home + "/installed.json", { flatpak: [{ app: "org.gimp.GIMP", installation: "user", version: "3.0.4" }], runtimes: [], pacman: { "google-chrome": "141.0-1", foot: "1.24.0-1" }, explicit: ["google-chrome"], nova: ["foot"] })
    steps = [
      function () { return !writer.running },
      function () { write(home + "/behind.json", { apps: [chrome, gimp, tool], unreachable: [] }) },
      function () { return !writer.running },
      function () { store.open(JSON.stringify({ page: "updates" })) },
      function () { return store.catalog !== null && store.behind !== null && updatesPage() !== null && rows().length === 3 },
      function () {
        check(store.page === "updates", "the App Center opens on its Updates")
        check(rows().map(function (r) { return r.modelData.name }).join(",") === "GIMP,Google Chrome,Tool", "each app behind, by name, the catalog's or Flathub's")
        check(note("141.0-1 → 142.0-1") && note("3.0.4 → 3.0.6"), "with the version installed and the newer one")
        check(sidebarCount() === 3, "their count beside Updates in the sidebar")
        check(JSON.stringify(test.told) === JSON.stringify(["google-chrome"]), "what was found of Chrome and VS Code is told to the bar's badge")
        check(button("Update All") !== null && rows().every(function (r) { return button("Update", r) !== null }), "Update All, and Update for each")
        button("Update", row("google-chrome")).clicked()
      },
      function () { return called("nova-update-run --apps-only --only google-chrome") },
      function () {
        check(true, "Update runs nova update for that app alone")
        write(home + "/systemctl-active", "active")
      },
      function () { return !writer.running },
      function () { write(runDir + "/apps.json", { state: "running", text: "Building", progress: -1, scope: "apps", only: "google-chrome", at: ["google-chrome"], apps: [], failed: [], held: [] }) },
      function () { return store.appsRun.running && row("google-chrome").st.action === "busy" },
      function () {
        check(row("google-chrome").st.text === "Building…" && note("Building…"), "the app at work says what it does")
        check(button("Update All") === null && button("Update", row("org.gimp.GIMP")) === null, "nothing else starts while it runs")
        check(button("Stop") !== null, "Stop, while it runs")
        button("Stop").clicked()
      },
      function () { return called("nova-update-run --stop") },
      function () {
        check(button("Stopping…") !== null && button("Stop") === null, "Stop asks the run to stop, and says it is stopping")
        write(home + "/behind.json", { apps: [gimp, tool], unreachable: [] })
      },
      function () { return !writer.running },
      function () { write(home + "/systemctl-active", "inactive") },
      function () { return !writer.running },
      function () { write(runDir + "/apps.json", { state: "done", scope: "apps", only: "google-chrome", at: [], apps: ["google-chrome"], failed: [], held: [] }) },
      function () { return !store.appsRun.running && rows().length === 2 },
      function () {
        check(row("google-chrome") === null && sidebarCount() === 2, "done: the list is read again, without it")
        check(button("Stop") === null && button("Stopping…") === null && !store.appsRun.stopping, "no Stop once it is over")
        check(called("nova-apps-behind --refresh"), "asked anew, past the half hour an answer is kept")
        check(test.told[test.told.length - 1] === "", "and the badge is told Chrome is up to date")
      },
      function () { return button("Check Again") !== null },
      function () {
        test.refreshes = count("nova-apps-behind --refresh")
        button("Check Again").clicked()
      },
      function () { return count("nova-apps-behind --refresh") > test.refreshes },
      function () {
        check(true, "Check Again asks anew")
        check(note("Update Flathub apps automatically") && autoSwitch() !== null && autoSwitch().checked, "Flathub's apps update by themselves, unless turned off")
        autoSwitch().clicked()
      },
      function () { return called("nova-apps-autoupdate off") },
      function () { return store.autoUpdate === "off" && !autoSwitch().checked },
      function () {
        check(true, "turned off from the Updates page")
        button("Update All").clicked()
      },
      function () { return called("nova-update-run --apps-only") },
      function () {
        check(true, "Update All runs nova update for every app")
        write(runDir + "/apps.json", { state: "problems", scope: "apps", only: "", at: [], apps: [], failed: ["flathub"], reasons: { flathub: "Flathub's apps could not be updated" }, held: [] })
      },
      function () { return row("org.gimp.GIMP") && row("org.gimp.GIMP").st.error !== "" },
      function () {
        check(row("org.gimp.GIMP").st.error === "Flathub could not update it." && note("Flathub could not update it."), "an app Flathub could not update says so")
        check(button("Update", row("org.gimp.GIMP")) !== null, "and can be tried again")
        write(home + "/behind.json", { apps: [chrome, gimp, tool], unreachable: ["flathub"] })
      },
      function () { return !writer.running },
      function () { write(runDir + "/apps.json", { state: "done", scope: "apps", only: "google-chrome", at: [], apps: [], failed: [], held: ["google-chrome"] }) },
      function () { store.readBehind() },
      function () { return row("google-chrome") !== null && row("google-chrome").st.action === "review" },
      function () {
        check(note("The app's build instructions changed since you last reviewed them") && button("Review…", row("google-chrome")) !== null && button("Update", row("google-chrome")) === null, "a held recipe: Review, and no Update")
        check(note("Flathub's apps could not be checked: Flathub did not answer.") && button("Try Again") !== null, "what could not be checked is said, with another try")
        button("Review…", row("google-chrome")).clicked()
      },
      function () { return updatesPage().recipe.commit !== "" },
      function () {
        check(note("diff for google-chrome\n") && button("Not Now", row("google-chrome")) !== null, "the recipe's change, to read")
        button("Build", row("google-chrome")).clicked()
      },
      function () { return called("nova-update-run --apps-only --only google-chrome --approve google-chrome=" + test.commit) },
      function () {
        check(true, "Build builds it at the commit that was read")
        write(home + "/systemctl-active", "active")
      },
      function () { return !writer.running },
      function () { write(runDir + "/status.json", { state: "running", text: "Downloading", progress: 30 }) },
      function () { return store.novaRun.running },
      function () {
        check(note("Nova is being updated. Apps can be updated once it is done.") && button("Update", row("org.gimp.GIMP")) === null && button("Update All") === null,
          "while Nova's own update runs, no app's starts")
        write(runDir + "/status.json", { state: "done", restart: false })
      },
      function () { return !store.novaRun.running },
      function () {
        write(home + "/installed.json", { flatpak: [], runtimes: [], pacman: { foot: "1.24.0-1" }, explicit: [], nova: ["foot"], browser: "offline" })
      },
      function () { return !writer.running },
      function () { store.readInstalled() },
      function () { return store.installed && store.installed.browser === "offline" },
      function () {
        var st = store.statusOf(store.catalog.byId["com.google.Chrome"])
        check(st.action === "later" && st.note === "Installs by itself once online.", "Chrome to come once online: no Get")
        write(home + "/installed.json", { flatpak: [], runtimes: [], pacman: { foot: "1.24.0-1" }, explicit: [], nova: ["foot"], browser: "failed" })
      },
      function () { return !writer.running },
      function () { store.readInstalled() },
      function () { return store.installed && store.installed.browser === "failed" },
      function () {
        var st = store.statusOf(store.catalog.byId["com.google.Chrome"])
        check(st.action === "get" && st.getLabel === "Install Again" && st.note === "It could not be installed.", "Chrome given up on: Install Again")
        var steam = store.statusOf(store.catalog.byId["com.valvesoftware.Steam"])
        check(steam.action === "get" && steam.getLabel === "Get" && steam.note === "", "another app is as it was")
      }
    ]
    next.start()
  }
}
