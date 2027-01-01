import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/menu/MenuModel.js" as MenuModel

// What the menu's search finds, and in what order: Nova's own menu.jsonc and
// Settings' own pages, with the apps of an ordinary computer. The first row is what Return takes, so
// most of these say which that is.
ShellRoot {
  id: test

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  FileView {
    id: shipped
    path: Quickshell.env("TEST_PLUGINS") + "/../../default/menu.jsonc"
    blockLoading: true
  }

  FileView {
    id: pages
    path: Quickshell.env("TEST_PLUGINS") + "/settings/pages.json"
    blockLoading: true
  }

  readonly property var apps: [
    ["org.mozilla.firefox", "Firefox", "Web Browser", ["internet", "www", "browser", "web", "explorer"]],
    ["org.gnome.Nautilus", "Files", "", ["folder", "manager", "explore", "disk", "filesystem"]],
    ["org.kde.kate", "Kate", "Advanced Text Editor", ["text", "editor", "programming"]],
    ["foot", "Foot", "Terminal", ["shell", "prompt", "command", "commandline"]],
    ["org.kde.konsole", "Konsole", "Terminal", ["terminal", "console", "shell", "prompt"]],
    ["libreoffice-writer", "LibreOffice Writer", "Word Processor", ["text", "letter", "document"]],
    ["libreoffice-calc", "LibreOffice Calc", "Spreadsheet", ["accounting", "stats", "chart"]],
    ["nova-calculator", "Calculator", "", ["math", "sum"]],
    ["nova-app-store", "App Center", "Apps", ["install", "remove", "software", "store", "flathub"]],
    ["com.spotify.Client", "Spotify", "Music Player", ["music", "songs"]],
    ["org.telegram.desktop", "Telegram", "", ["chat", "messaging"]],
    ["steam:570", "Dota 2", "Steam", ["game"]],
    ["org.kde.okular", "Okular", "Document Viewer", ["pdf", "document"]],
    ["org.gimp.GIMP", "GNU Image Manipulation Program", "Image Editor", ["gimp", "paint", "photo"]],
    ["code", "Visual Studio Code", "Text Editor", ["vscode"]]
  ].map(app => ({ id: app[0], name: app[1], line: app[2], icon: "", words: app[3], run: ["true"] }))

  property var catalog: null

  function keys(query, memory, answers) {
    return MenuModel.searchRows(catalog, "root", query, answers || MenuModel.noAnswers(), memory || null).map(row => row.key)
  }

  // A computer with Wi-Fi, where Settings has no page Network.
  readonly property var wireless: ({ when: new Map([["settings.network", false]]), checked: new Map() })

  // Each query of <firsts> that does not find its item first.
  function wrong(firsts, memory) {
    const found = query => keys(query, memory, wireless)
    return Object.keys(firsts).filter(query => found(query)[0] !== firsts[query]).map(query => query + " → " + found(query).slice(0, 3).join(" "))
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function run() {
    catalog = MenuModel.catalogOf(MenuModel.withPages(MenuModel.readMenuFile(shipped.text()), pages.text()), new Map(),
      MenuModel.appItems(apps).concat(MenuModel.modeItems(["power-saver", "balanced", "performance"], "balanced", mode => ({ "power-saver": "Power Saver", balanced: "Balanced", performance: "Performance" })[mode], () => "P")))

    const firsts = {
      fire: "apps.org.mozilla.firefox", firefox: "apps.org.mozilla.firefox", browser: "apps.org.mozilla.firefox",
      files: "apps.org.gnome.Nautilus", calc: "apps.nova-calculator", writer: "apps.libreoffice-writer", office: "apps.libreoffice-writer",
      vsc: "apps.code", vscode: "apps.code", "studio code": "apps.code", gimp: "apps.org.gimp.GIMP", pdf: "apps.org.kde.okular", dota: "apps.steam:570",
      "app center": "apps.nova-app-store", store: "apps.nova-app-store", terminal: "apps.foot",
      wifi: "settings.wifi", "wi-fi": "settings.wifi", "wi fi": "settings.wifi", network: "settings.wifi", bluetooth: "settings.bluetooth", display: "settings.displays",
      volume: "settings.sound", audio: "settings.sound", "dark mode": "settings.appearance", update: "settings.updates", "time zone": "settings.date-time",
      screenshot: "capture.screenshot", record: "capture.screenrecord", "stop recording": "capture.screenrecord", emoji: "capture.emoji", clipboard: "capture.clipboard", lock: "system.lock", sleep: "system.suspend",
      restart: "system.reboot", "shut down": "system.shutdown", "Shut Down…": "system.shutdown", "power off": "system.shutdown", "log out": "system.logout",
      theme: "style.theme", wallpaper: "style.background", "toggle night": "toggle.nightlight", "restart wifi": "system.service.wifi",
      "power saver": "power.power-saver", balanced: "power.balanced", settings: "settings"
    }
    check(wrong(firsts).length === 0, "a word finds first what a person means by it (" + wrong(firsts).join("; ") + ")")

    const open = MenuModel.windowItems([
      { address: "1a", title: "Budget 2027 — LibreOffice Calc", app: "LibreOffice Calc", icon: "calc", place: "workspace 4" },
      { address: "2b", title: "Physics course — Mozilla Firefox", app: "Firefox", icon: "firefox", place: "workspace 2" }])
    const seen = query => MenuModel.searchRows(catalog, "root", query, MenuModel.noAnswers(), null, open).map(row => row.key)
    check(seen("budget")[0] === "window:1a" && seen("physics")[0] === "window:2b", "an open window is found by its title")
    check(seen("firefox")[0] === "apps.org.mozilla.firefox" && seen("firefox")[1] === "window:2b", "and by its app's name, after the app")
    const found = MenuModel.searchRows(catalog, "root", "budget", MenuModel.noAnswers(), null, open)[0]
    check(found.line === "Open on workspace 4" && found.item.address === "1a", "with where it is")
    check(!MenuModel.menuRows(catalog, "root", MenuModel.noAnswers()).some(row => row.kind === "window"), "and is in no menu")

    const timer = query => MenuModel.timerRows(query).map(row => [row.label, row.line].concat(row.item.run.slice(1)).join("|")).join()
    check(timer("timer 10 min tea") === "Timer for 10 minutes|tea|10m|tea" && timer("1h timer") === "Timer for 1 hour|Says when the time is up|1h" && timer("Timer 5") === "Timer for 5 minutes|Says when the time is up|5m",
      "a timer is set by typing it")
    check(["timer", "timer 0", "timer 30 h", "egg timer", "timers 5"].every(query => timer(query) === ""), "and only then")

    const typos = { firefix: "apps.org.mozilla.firefox", frefox: "apps.org.mozilla.firefox", ifrefox: "apps.org.mozilla.firefox", spotfy: "apps.com.spotify.Client", telegarm: "apps.org.telegram.desktop",
      calcualtor: "apps.nova-calculator", bluetoth: "settings.bluetooth", screnshot: "capture.screenshot", blutooth: "settings.bluetooth", terminla: "apps.foot", settigns: "settings" }
    check(wrong(typos).length === 0, "a slip of a finger is forgiven (" + wrong(typos).join("; ") + ")")
    check(keys("qqqq").length === 0 && keys("xyzzy").length === 0 && keys("...").length === 0 && keys("").length === 0, "nonsense finds nothing")
    check(!keys("fire").includes("apps.org.gnome.Nautilus"), "what is spelt right finds nothing that is only close")

    // Return on a search never ends the session.
    const ending = Array.from(catalog.items.values()).filter(item => /nova-system-(logout|reboot|shutdown)/.test(item.command)).map(item => item.id)
    const reached = ["log out", "now", "restart", "restart now", "shut down", "system", "s", "l", "r"].filter(query => keys(query).some(key => ending.includes(key)))
    check(ending.length === 3 && reached.length === 0, "what closes every app is never a search's row, only the question before it (" + reached.join(", ") + ")")

    const rows = MenuModel.searchRows(catalog, "root", "wifi", MenuModel.noAnswers(), null)
    check(rows[0].line === "Settings" && rows.find(row => row.key === "system.service.wifi").line === "System › Restart a Service", "a row says where it is")
    const without = { when: new Map([["settings.bluetooth", false]]), checked: new Map() }
    check(!keys("bluetooth", null, without).includes("settings.bluetooth") && keys("bluetooth", null, without)[0] === "system.service.bluetooth", "what this computer has not got is not found")
    check(MenuModel.searchRows(catalog, "toggle", "night", MenuModel.noAnswers(), null).map(row => row.key).join() === "toggle.nightlight", "a search in a menu stays in it")

    still()
    learning()
    console.log("DONE")
    Qt.quit()
  }

  // Once the row one is after is first, more of its name keeps it there, and
  // the rows left stand in the order they had.
  function still() {
    const jumps = []
    for (const name of ["firefox", "calculator", "spotify", "bluetooth", "displays", "screenshot", "konsole", "telegram"]) {
      const target = keys(name)[0]
      let first = false
      let before = []
      for (let length = 1; length <= name.length; length++) {
        const now = keys(name.slice(0, length))
        if (first && now[0] !== target) jumps.push(name.slice(0, length) + " has " + now[0])
        first = first || now[0] === target
        if (length > 2 && before.length > 0 && !now.every(key => before.includes(key))) jumps.push(name.slice(0, length) + " brings new rows")
        before = now
      }
      if (!first) jumps.push(name + " never first")
    }
    check(jumps.length === 0, "the list narrows as a name is typed, and what came first stays first (" + jumps.join("; ") + ")")
  }

  function learning() {
    const day = 24 * 3600 * 1000
    const now = 20000 * day
    let memory = MenuModel.readMemory("")
    check(keys("t", memory).join() === keys("t").join(), "nothing used yet changes nothing")

    memory = MenuModel.remembered(memory, "", "apps.org.kde.konsole", now)
    check(keys("terminal", memory)[0] === "apps.org.kde.konsole", "of two that fit as well, the one used comes first")
    check(keys("foot", memory)[0] === "apps.foot", "but never before one that fits better")

    check(keys("te", memory)[0] === "apps.org.telegram.desktop", "nor does use alone")
    memory = MenuModel.remembered(memory, "te", "apps.org.kde.konsole", now)
    check(keys("te", memory)[0] === "apps.org.kde.konsole" && keys("t", memory)[0] === "apps.org.kde.konsole",
      "what was picked for some letters comes first for them, and while they are typed")
    check(keys("tel", memory)[0] === "apps.org.telegram.desktop", "and not for others")
    memory = MenuModel.remembered(memory, "te", "apps.org.telegram.desktop", now)
    check(keys("te", memory)[0] === "apps.org.telegram.desktop", "the last pick counts")

    // Ten times last spring, or three times this week.
    let habit = MenuModel.readMemory("")
    for (let i = 0; i < 10; i++) habit = MenuModel.remembered(habit, "", "apps.foot", now - 100 * day)
    for (let i = 0; i < 3; i++) habit = MenuModel.remembered(habit, "", "apps.org.kde.konsole", now)
    check(keys("terminal", habit)[0] === "apps.org.kde.konsole", "a habit of now counts more than an old one")

    const again = MenuModel.readMemory(MenuModel.writtenMemory(memory))
    check(JSON.stringify(Array.from(again.picks)) === JSON.stringify(memory.picks) && again.uses.size === memory.uses.size && keys("te", again)[0] === keys("te", memory)[0],
      "it is kept in a file and read back")
    for (const broken of ["{", "[]", "3", '{"uses":5,"picks":[1,["a"]]}']) check(MenuModel.readMemory(broken).picks.length === 0, "a broken one is none: " + broken)
    for (let i = 0; i < 400; i++) memory = MenuModel.remembered(memory, "q" + i, "apps.x" + i, now + i * 1000)
    check(memory.uses.size === 200 && memory.picks.length === 200, "and it never grows past 200")
  }
}
