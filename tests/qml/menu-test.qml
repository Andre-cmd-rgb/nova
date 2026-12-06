import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/menu"
import "plugins/menu/MenuModel.js" as MenuModel
import "Commons/PowerMode.js" as PowerMode
import "services/AppSearch.js" as AppSearch

// The menu: a user file's entry changes only what it names, a comma inside a
// string is the string's, comments may stand after entries, a label may be a
// number, an id may be a name JavaScript objects have, a menu its when:
// hides keeps what is under it out of search, a label ending in an
// ellipsis is an exact match, a menu's word with an entry's finds the entry,
// a when: bash cannot read or that exits answers only for its own row, two
// apps of one name keep one order, two rows that open one thing are one (the
// App Center's entry and the menu's own), a provider's values each get a row, a
// guard about the shell's own state or one marked once and asked already is
// answered without bash, and a chooser still waiting when another takes its
// place is answered as cancelled.
ShellRoot {
  id: test

  property string dir: Quickshell.env("HOME")

  ChooserRequest { id: request }

  FileView {
    id: shippedMenu
    path: Quickshell.env("TEST_PLUGINS") + "/../../default/menu.jsonc"
    blockLoading: true
  }

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function begin(name) {
    request.begin(dir + "/" + name + ".selection", dir + "/" + name + ".done")
  }

  // Search answers with every when: as given, by id.
  function answered(when) {
    return { when: new Map(Object.entries(when)), checked: new Map() }
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function run() {
    const shipped = MenuModel.readMenuFile('{ "settings": { "label": "Settings", "icon": "S", "action": "nova-settings" } }')
    const mine = MenuModel.readMenuFile('{ "settings": { "icon": "X" }, }')
    const settings = MenuModel.catalogOf(shipped, mine).items.get("settings")
    check(settings.icon === "X" && settings.label === "Settings" && settings.command === "nova-settings"
      && settings.kind === "action", "a user entry naming only an icon keeps the label and action")

    const read = MenuModel.readMenuFile('{\n  // a comment\n  "a": { "label": "x,}", "action": "echo \\"y,]\\" ,]", },\n}')
    check(read.size === 1 && read.get("a").label === "x,}" && read.get("a").action === 'echo "y,]" ,]',
      "a comma inside a string stays, a trailing one goes")

    const commented = MenuModel.readMenuFile('{ "a": { "label": "A" }, // the first\n  /* the second, */ "b": { "label": "B" } /* the end */ }')
    check(commented.size === 2 && commented.get("a").label === "A" && commented.get("b").label === "B",
      "comments after an entry and in blocks leave every entry read")

    const odd = MenuModel.catalogOf(MenuModel.readMenuFile(
      '{ "mine": { "label": 2048, "action": "a" }, "constructor": { "label": "Builder", "action": "b" }, "toString": { "label": "Words", "action": "c" } }'), new Map())
    const found = query => MenuModel.searchRows(odd, "root", query, MenuModel.noAnswers()).map(row => row.key).join(",")
    check(odd.items.get("mine").label === "2048" && found("20") === "mine" && found("m") === "mine",
      "a label written as a number is shown and searched as its text, and spoils no other search")
    check(found("builder") === "constructor" && found("words") === "toString",
      "entries named constructor and toString are listed and found")

    const nested = MenuModel.catalogOf(MenuModel.readMenuFile(
      '{ "tools": { "label": "Tools", "when": "false" }, "tools.hammer": { "label": "Hammer", "action": "a" }, "tools.kit": { "label": "Kit" }, '
      + '"tools.kit.saw": { "label": "Saw", "action": "b" }, "bench": { "label": "Bench" }, "bench.vise": { "label": "Vise", "action": "c" } }'), new Map())
    const seek = (menuId, query, when) => MenuModel.searchRows(nested, menuId, query, answered(when)).map(row => row.key).join(",")
    check(seek("root", "hammer", { tools: false }) === "" && seek("root", "saw", { tools: false }) === "" && seek("root", "vise", { tools: false }) === "bench.vise",
      "search finds nothing under a menu its when: hides, and the rest as before")
    check(seek("root", "hammer", { tools: true }) === "tools.hammer" && seek("root", "saw", { tools: true }) === "tools.kit.saw" && seek("tools", "saw", { tools: false }) === "tools.kit.saw",
      "search finds what is under a menu its when: shows, and within the menu itself")

    // An ellipsis says an entry asks first; it is still an exact match for
    // its words. A find with a word only in a menu above it comes last, and
    // a word only the menu has finds none of what is under it.
    const asks = MenuModel.catalogOf(MenuModel.readMenuFile(
      '{ "room": { "label": "Room" }, "room.closet": { "label": "Closet", "action": "a" }, "doors": { "label": "Doors" }, "doors.close": { "label": "Close...", "action": "b" }, '
      + '"doors.lock": { "label": "Lock", "action": "c" }, "lock": { "label": "Lock Screen", "action": "d" } }'), new Map())
    const asked = query => MenuModel.searchRows(asks, "root", query, MenuModel.noAnswers()).map(row => row.key).join(",")
    check(asked("close") === "doors.close,room.closet" && asked("Close...") === asked("close") && asked("close…") === asked("close"),
      "a label ending in an ellipsis is an exact match for its words (" + asked("close") + ")")
    check(asked("...") === "" && asked("…") === "" && asked("   ...  ") === "",
      "a query of only an ellipsis finds nothing (" + asked("...") + "; " + asked("…") + ")")
    check(asked("doors lock") === "doors.lock" && asked("lock") === "lock,doors.lock" && asked("doors") === "doors",
      "a menu's word and an entry's find the entry, and the menu's alone only the menu (" + asked("doors lock") + "; " + asked("doors") + ")")

    const files = [{ id: "org.b.Files", name: "Files" }, { id: "org.a.Files", name: "Files" }, { id: "org.c.Editor", name: "Editor" }]
    const order = entries => AppSearch.sortedEntries(entries, null).map(row => row.entry.id).join(",")
    check(order(files) === "org.c.Editor,org.a.Files,org.b.Files" && order(files.slice().reverse()) === order(files),
      "two apps of one name are listed in one order, whatever order they come in")

    // One row for each thing a row opens. Nova's menu with the App Center's
    // entry, as on Andre's P1 on 12-03, where "app" listed App Center twice:
    // the menu's own (a glyph, no line) and the entry's (its icon, Apps).
    const withApps = (catalog, entries) => MenuModel.withApps(catalog, MenuModel.appItems({
      sortedEntries: () => AppSearch.sortedEntries(entries, null),
      entrySubtext: AppSearch.entrySubtext,
      entryName: AppSearch.entryName
    }))
    const store = { id: "nova-app-store", name: "App Center", genericName: "Apps", icon: "nova-app-store", execString: "nova apps store %u",
      keywords: ["install", "remove", "software", "store", "apps", "flathub", "flatpak", "package"] }
    const novaMenu = withApps(MenuModel.catalogOf(MenuModel.readMenuFile(shippedMenu.text()), new Map()), [store,
      { id: "org.gnome.Nautilus", name: "Files", genericName: "", icon: "org.gnome.Nautilus", execString: "nautilus --new-window %U", keywords: [] }])
    const search = (catalog, query) => MenuModel.searchRows(catalog, "root", query, MenuModel.noAnswers())
    const keys = rows => rows.map(row => row.key + (row.section ? "/" + row.section : "")).join(",")
    const app = search(novaMenu, "app")
    const places = ["apps", "apps.nova-app-store/deeper", "settings.appearance/deeper", "settings.apps/deeper"].map(key => keys(app).split(",").indexOf(key))
    check(app.filter(row => row.label === "App Center").length === 1 && !app.some(row => row.key === "store")
      && places[0] === 0 && places.every((place, i) => i === 0 || place > places[i - 1]),
      "a search for app lists the App Center once, the entry with its icon, after the divider (" + keys(app) + ")")
    check(keys(search(novaMenu, "app center")) === "apps.nova-app-store" && keys(search(novaMenu, "store")) === "apps.nova-app-store",
      "and the App Center alone, with no divider, for its name (" + keys(search(novaMenu, "app center")) + ")")
    const plainStore = withApps(MenuModel.catalogOf(MenuModel.readMenuFile(shippedMenu.text()), new Map()), [Object.assign({}, store, { icon: "" })])
    check(keys(search(plainStore, "app center")) === "store", "an entry with no icon gives way to the menu's own")

    // Two entries that run one program are one app, its Exec read as the
    // specification says: field codes, quotes, Flatpak's marks and
    // /usr/bin/ make no other program, and %% is a %. Two apps of one name
    // that run two programs stay two.
    const editors = withApps(MenuModel.catalogOf(new Map(), new Map()), [
      { id: "nova-editor", name: "Editor", genericName: "", icon: "", execString: "nova-editor" },
      { id: "org.nova.Editor", name: "Editor", genericName: "Text Editor", icon: "org.nova.Editor", execString: '/usr/bin/nova-editor %F' },
      { id: "org.nova.Viewer", name: "Viewer", genericName: "", icon: "viewer", execString: '/usr/bin/flatpak run --command=view org.nova.Viewer @@u %U @@' },
      { id: "nova-viewer", name: "Viewer", genericName: "", icon: "", execString: '"/usr/bin/flatpak" run --command=view org.nova.Viewer' },
      { id: "org.a.Notes", name: "Notes", genericName: "", icon: "a", execString: "a-notes %U" },
      { id: "org.b.Notes", name: "Notes", genericName: "", icon: "b", execString: "b-notes %U" },
      { id: "org.c.Percent", name: "Percent", genericName: "", icon: "", execString: "percent 100%%" },
      { id: "org.c.Sum", name: "Sum", genericName: "", icon: "", execString: "percent 100%" }
    ])
    const listed = MenuModel.menuRows(editors, "apps", MenuModel.noAnswers(), false).map(row => row.key).join(",")
    check(listed === "apps.org.nova.Editor,apps.org.a.Notes,apps.org.b.Notes,apps.org.c.Percent,apps.org.nova.Viewer"
      && keys(search(editors, "editor")) === "apps.org.nova.Editor" && keys(search(editors, "notes")) === "apps.org.a.Notes,apps.org.b.Notes",
      "two entries of one program are one row, the one with an icon and a line; two apps of one name stay two (" + listed + ")")

    // An entry of the menu that opens an app's entry by its ID is that app,
    // in any case; two entries of the menu that run one command are one row,
    // the first; commands that differ only in a % are two (field codes are
    // an Exec's alone).
    const menuFile = MenuModel.readMenuFile('{ "files": { "label": "Files", "action": "nova-launch -- org.gnome.nautilus.desktop" }, '
      + '"open": { "label": "Open Files", "action": "gtk-launch org.gnome.Nautilus" }, "tools": { "label": "Tools" }, '
      + '"tools.hour": { "label": "Hour", "action": "date +%H" }, "tools.minute": { "label": "Minute Hour", "action": "date +%M" }, '
      + '"tools.again": { "label": "Files Again", "action": "nova-launch -- gtk-launch org.gnome.Nautilus.desktop" }, '
      + '"clock": { "label": "Clock", "action": "date" }, "tools.clock": { "label": "Clock Too", "action": "  date " } }')
    const filesApp = { id: "org.gnome.Nautilus", name: "Files", genericName: "", icon: "org.gnome.Nautilus", execString: "nautilus --new-window %U" }
    const ours = withApps(MenuModel.catalogOf(menuFile, new Map()), [filesApp])
    const theirs = withApps(MenuModel.catalogOf(menuFile, new Map()), [Object.assign({}, filesApp, { icon: "" })])
    check(keys(search(ours, "files")) === "apps.org.gnome.Nautilus" && keys(search(theirs, "files")) === "files",
      "an entry that opens an app by its ID is that app: its row with an icon, or else the menu's own (" + keys(search(theirs, "files")) + ")")
    check(keys(search(ours, "clock")) === "clock" && keys(search(ours, "hour")) === "tools.hour,tools.minute",
      "two entries of one command are one row, the first; two commands that differ only in a % are two (" + keys(search(ours, "hour")) + ")")
    const update = MenuModel.menuRows(novaMenu, "update", MenuModel.noAnswers(), false).map(row => row.key)
    check(update.includes("update.nova") && update.includes("update.firmware"),
      "a menu of menu.jsonc keeps each of its entries: Update's Nova and Firmware, which open one page (" + update.join(", ") + ")")

    check(AppSearch.launchWords("org.gnome.Nautilus").join(" ") === "nova-launch -- org.gnome.Nautilus.desktop"
      && AppSearch.launchWords("org.telegram.desktop").join(" ") === "nova-launch -- org.telegram.desktop.desktop",
      "an app is launched by its entry, through nova-launch alone")
    check(AppSearch.launchWords("Steam Link").join("|") === "nova-launch|--|gtk-launch|Steam Link.desktop"
      && AppSearch.launchWords("wine-Programs-Foo $(x)").join("|") === "nova-launch|--|gtk-launch|wine-Programs-Foo $(x).desktop",
      "an ID uwsm will not take goes through gtk-launch, as one word")
    check(AppSearch.launchWords("").length === 0 && AppSearch.launchWords(undefined).length === 0, "no ID, nothing to run")
    check(AppSearch.launchWords("com.mojang.Minecraft", true).join(" ") === "nova-launch -- com.mojang.Minecraft.desktop"
      && AppSearch.launchWords("Steam Link", true).join("|") === "nova-power|prefer|nova-launch|--|gtk-launch|Steam Link.desktop",
      "an entry that asks for the discrete GPU starts through nova power prefer: nova-launch's reads it, gtk-launch's is told")

    const fonts = MenuModel.providerItems("style.font", "Fira Code\nJetBrains Mono\n  Fira Code  \n\nFira-Code\n", "F", value => "set " + value)
    check(fonts.map(row => row.id + "=" + row.icon + "=" + row.command).join(" ")
      === "style.font.jetbrains-mono=F=set JetBrains Mono style.font.fira-code=✓=set Fira Code style.font.fira-code-=F=set Fira-Code",
      "a provider's values each get a row, the one set now a ✓, and two of one id one each")
    const modes = MenuModel.providerItems("power", "balanced\npower-saver\nbalanced\nperformance\n", "P", value => "set " + value, PowerMode.name)
    check(modes.map(row => row.id + "=" + row.icon + "=" + row.label + "=" + row.command).join(" ")
      === "power.power-saver=P=Power Saver=set power-saver power.balanced=✓=Balanced=set balanced power.performance=P=Performance=set performance",
      "a power mode is shown by its name, the one Settings shows, and set by power-profiles-daemon's")
    const powered = MenuModel.withFilled(MenuModel.catalogOf(MenuModel.readMenuFile(
      '{ "power": { "label": "Power Mode", "provider": "p" }, "net": { "label": "Wi-Fi", "action": "w" } }'), new Map()),
      "power", MenuModel.providerItems("power", "\npower-saver\nbalanced\n", "P", value => value, PowerMode.name))
    const first = query => (MenuModel.searchRows(powered, "root", query, MenuModel.noAnswers())[0] || {}).key
    check(["power saver", "power-saver", "Power_Saver", "saver"].every(query => first(query) === "power.power-saver"),
      "and found first by either name, with - or _ for the space")
    check(first("wi-fi") === "net" && first("wi fi") === "net" && first("wifi") === undefined,
      "a label with a hyphen is found with it or a space, not run together")

    const guarded = MenuModel.catalogOf(MenuModel.readMenuFile(
      '{ "leaving": { "label": "Leaving", "when": "exit 1", "action": "d" }, "staying": { "label": "Staying", "when": "left=1; exit 0", "action": "e" }, '
      + '"here": { "label": "Here", "when": "[[ -z ${left-} ]]", "action": "f" }, "on": { "label": "On", "when": "true", "action": "a" }, "broken": { "label": "Broken", "when": "((( ", "action": "b" }, "it\'s": { "label": "Quoted", "checked": "true", "action": "c" } }'), new Map())
    guards.command = ["bash", "-c", MenuModel.guardScript(guarded, MenuModel.noAnswers())]

    // Nova's menu: the guards about the shell's own state are its to answer,
    // each one of them, and a fact it does not know is bash's.
    const nova = MenuModel.catalogOf(MenuModel.readMenuFile(shippedMenu.text()), new Map())
    const facts = { doNotDisturb: true, caffeine: false, screenTime: true, transparentBar: false, recording: true }
    const known = MenuModel.knownAnswers(nova, facts, new Map())
    const own = { "toggle.notifications": true, "toggle.caffeine": false, "toggle.screentime": true, "style.bar": false }
    check(Object.keys(own).every(id => known.checked.get(id) === own[id]) && known.checked.size === Object.keys(own).length,
      "the shell answers its own state in Nova's menu, every one of them (" + JSON.stringify(Array.from(known.checked)) + ")")
    const script = MenuModel.guardScript(nova, known)
    check(!/nova-shell|nova-bar|nova-caffeine|nova-screentime|nova-session-pgrep/.test(script), "the script asks bash none of what the shell answers")
    check(known.when.get("capture.screenrecord.stop") === true && known.when.size === 1,
      "a recording running, as the bar's indicator found, shows Stop Recording without asking bash")
    const halfOwn = MenuModel.catalogOf(MenuModel.readMenuFile('{ "awake": { "label": "Awake", "when": "true", "checked": "nova-caffeine armed", "action": "a" } }'), new Map())
    const halfScript = MenuModel.guardScript(halfOwn, MenuModel.knownAnswers(halfOwn, facts, new Map()))
    check(!halfScript.includes("nova-caffeine") && halfScript.includes("echo w1 'awake'"),
      "a row whose checked: the shell answers still has its when: asked of bash")

    // An entry Nova no longer has, which the user's file still names, is
    // not a row: neither what it changed of Nova's nor a whole copy of it.
    const retired = MenuModel.catalogOf(MenuModel.readMenuFile(shippedMenu.text()), MenuModel.readMenuFile(
      '{ "toggle.airdrop": { "icon": "A" }, "settings.airdrop": { "label": "AirDrop", "action": "nova-settings airdrop" }, "toggle.mine": { "label": "Mine", "action": "m" } }'))
    check(!retired.items.has("toggle.airdrop") && !retired.items.has("settings.airdrop") && retired.items.has("toggle.mine")
      && !retired.kids.get("toggle").some(item => /airdrop/i.test(item.id + item.label)),
      "the user's entries for AirDrop, which Nova no longer has, are dropped as they are read, and their own new ones kept")
    const unknown = MenuModel.knownAnswers(nova, { doNotDisturb: null }, new Map())
    check(!unknown.checked.has("toggle.notifications") && !unknown.when.has("capture.screenrecord.stop")
      && MenuModel.guardScript(nova, unknown).includes("nova-shell notifications dndState") && MenuModel.guardScript(nova, unknown).includes("nova-session-pgrep"),
      "a fact the shell does not know is asked of bash")

    // Once: the first run asks it, the next ones keep its answer.
    check(nova.items.get("toggle.laptop-display").once && !nova.items.get("toggle.touchpad").once, "Nova marks once what the computer is, not what is plugged in")
    const firstRun = MenuModel.knownAnswers(nova, facts, new Map())
    check(!firstRun.when.has("toggle.laptop-display") && MenuModel.guardScript(nova, firstRun).includes("nova-hw-laptop"), "a when: marked once is asked the first time")
    const heard = MenuModel.readAnswers("w1 toggle.laptop-display\nw0 toggle.touchpad\n")
    const kept = MenuModel.keptOnce(nova, heard, new Map())
    const later = MenuModel.knownAnswers(nova, facts, kept)
    check(later.when.get("toggle.laptop-display") === true && !later.when.has("toggle.touchpad")
      && !MenuModel.guardScript(nova, later).includes("nova-hw-laptop") && MenuModel.guardScript(nova, later).includes("nova-hw-touchpad"),
      "its answer is kept, and the next runs ask only what can change")
    const both = MenuModel.withKnown(heard, later)
    check(both.when.get("toggle.touchpad") === false && both.when.get("toggle.laptop-display") === true && both.checked.get("toggle.notifications") === true,
      "the answers given at once are laid over bash's")

    // first: a menu takes its place. second: a chooser, third, which is
    // answered.
    begin("first")
    request.release()
    begin("second")
    begin("third")
    check(request.finish("b") && request.closedPath === "" && !request.finish(null), "an answered request is answered once")
    answers.running = true
  }

  Process {
    id: answers
    command: ["bash", "-c", 'sleep 1; cd "$1" && for f in first second third; do printf "%s:%s:%s " "$f" "$([ -e "$f.done" ] && echo done)" "$(cat "$f.selection" 2>/dev/null)"; done', "bash", test.dir]
    stdout: StdioCollector {
      onStreamFinished: {
        test.check(text === "first:done: second:done: third:done:b ",
          "a request another takes the place of is answered as cancelled, the last with its pick (" + text + ")")
        guards.running = true
      }
    }
  }

  Process {
    id: guards
    stdout: StdioCollector {
      onStreamFinished: {
        const answers = MenuModel.readAnswers(text)
        test.check(answers.when.get("on") === true && answers.when.get("broken") !== true && answers.checked.get("it's") === true,
          "a when: bash cannot read hides its own row, and leaves the others their answers")
        test.check(answers.when.get("leaving") === false && answers.when.get("staying") === true && answers.when.get("here") === true,
          "a when: that exits or sets a variable answers for its own row alone (" + JSON.stringify(Array.from(answers.when)) + ")")
        console.log("DONE")
        Qt.quit()
      }
    }
  }
}
