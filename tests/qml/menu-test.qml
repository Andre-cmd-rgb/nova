import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/menu"
import "plugins/menu/MenuModel.js" as MenuModel

// What the menu is made of: menu.jsonc read, with the user's laid over it, and
// Settings' own pages in it; routes; the when: and checked: of its entries,
// answered by the shell or by bash; and the chooser's answer to the command
// that waits for it. (menu-ranking-test has the search.)
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  function catalog(text, mine, added) {
    return MenuModel.catalogOf(MenuModel.readMenuFile(text), MenuModel.readMenuFile(mine || "{}"), added)
  }

  Waiter { id: waiter }

  FileView {
    id: shipped
    path: Quickshell.env("TEST_PLUGINS") + "/../../default/menu.jsonc"
    blockLoading: true
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(files)

  function files() {
    const read = MenuModel.readMenuFile('{\n  // a comment\n  "a": { "label": "x,}", "action": "echo \\"y,]\\" ,] // no comment", }, /* one, */ "b": {"label": "B"},\n}')
    check(read.size === 2 && read.get("a").label === "x,}" && read.get("a").action === 'echo "y,]" ,] // no comment',
      "menu.jsonc is read with comments and last commas, those in a string the string's")
    check(MenuModel.readMenuFile("{").size === 0 && MenuModel.readMenuFile("[]").size === 0 && MenuModel.readMenuFile("").size === 0,
      "one that cannot be read has no entries")

    const mine = catalog('{ "settings": { "label": "Settings", "icon": "S", "action": "nova-settings" } }', '{ "settings": { "icon": "X" }, "year": { "label": 2048, "action": "a" }, "constructor": { "label": "Builder", "action": "b" } }')
    const settings = mine.items.get("settings")
    check(settings.icon === "X" && settings.label === "Settings" && settings.command === "nova-settings" && mine.kids.get("root").length === 3,
      "the user's entry changes only the fields it names, and may add more")
    check(mine.items.get("year").label === "2048" && mine.items.get("constructor").label === "Builder", "a label may be a number, and an id any word")

    const nova = catalog(shipped.text())
    const routes = { root: "root", nothing: "root", capture: "capture", "Power_Menu": "system", theme: "style.theme", wallpaper: "style.background", background: "style.background", sleep: "system.suspend", suspend: "system.suspend", "capture.screenrecord": "capture.screenrecord" }
    const wrong = Object.keys(routes).filter(route => MenuModel.resolve(nova, route) !== routes[route])
    check(wrong.length === 0, "a route is an id or an alias, in any case (" + wrong.join(", ") + ")")
    const named = MenuModel.catalogOf(new Map(), new Map(), MenuModel.appItems([{ id: "x", name: "X", line: "", icon: "", words: ["capture"], run: [] }]))
    check(MenuModel.resolve(named, "capture") === "root", "an app's keyword is no route")

    const listed = [{ id: "battery", label: "Battery", icon: "B", when: "battery", words: ["charge"] }, { id: "power", label: "Power", icon: "P", when: "!battery" }, { id: "dictation", label: "Dictation", icon: "D" }, { id: "bar", label: "Bar", icon: "M" }]
    const paged = MenuModel.withPages(MenuModel.readMenuFile(shipped.text()), JSON.stringify(listed))
    const pages = Array.from(paged).filter(([id]) => id.startsWith("settings."))
    check(pages.map(([id, page]) => [id, page.when, page.action].join("|")).join(" ") === "settings.battery|nova-hw-battery|nova-settings battery settings.power|! nova-hw-battery|nova-settings power settings.dictation|command -v nova-dictation|nova-settings dictation settings.bar||nova-settings bar"
      && paged.get("settings.battery").aliases.join() === "charge" && paged.has("capture"), "each page Settings lists is the menu's too, where the computer has what it is for (" + JSON.stringify(pages) + ")")
    check(MenuModel.withPages(MenuModel.readMenuFile(shipped.text()), "").size === paged.size - 4, "and with no list the menu is there without them")

    guards()
  }

  // ------------------------------------------------------- when: and checked:

  function guards() {
    const nova = catalog(shipped.text())
    const facts = { doNotDisturb: true, caffeine: false, nightLight: true, transparentBar: false }
    const used = Array.from(nova.items.values()).map(item => item.fact).filter(Boolean).sort()
    check(used.join() === Object.keys(facts).sort().join(), "each fact the shell knows is one entry's (" + used.join() + ")")
    const known = MenuModel.knownAnswers(nova, facts, new Map())
    check(known.checked.get("toggle.notifications") === true && known.checked.get("toggle.caffeine") === false,
      "what the shell knows itself is answered by it")
    check(!MenuModel.guardScript(nova, known).includes("toggle.caffeine") && !MenuModel.knownAnswers(nova, { caffeine: null }, new Map()).checked.has("toggle.caffeine"),
      "bash is not asked for it, and what the shell does not know yet has no answer")

    const once = MenuModel.keptOnce(nova, MenuModel.readAnswers("w1 toggle.laptop-display\nw0 toggle.touchpad\n"), new Map())
    const later = MenuModel.knownAnswers(nova, facts, once)
    check(later.when.get("toggle.laptop-display") === true && !later.when.has("toggle.touchpad") && !MenuModel.guardScript(nova, later).includes("nova-hw-laptop"),
      "what is marked once is asked once")

    const toggles = MenuModel.menuRows(nova, "toggle", MenuModel.withKnown(MenuModel.noAnswers(), known)).map(row => row.key + " " + row.mark)
    check(toggles.includes("toggle.notifications on") && toggles.includes("toggle.caffeine off") && toggles.includes("toggle.touchpad off"), "a switch's row says on or off (" + toggles.join(", ") + ")")

    const odd = MenuModel.fileRows([{ path: "/h/a\nb/\u202Egpj.exe", folder: false }], "exe", "/h")[0]
    check(odd.label === "gpj.exe" && odd.line === "~/a b" && odd.item.run[3] === "/h/a\nb/\u202Egpj.exe", "a file's name is shown on one line and the way it runs, and opened as it is")

    const hidden = catalog('{ "tools": { "label": "Tools" }, "tools.saw": { "label": "Saw", "when": "x", "action": "a" }, "bench": { "label": "Bench" }, "bench.vise": { "label": "Vise", "action": "b" } }')
    const no = { when: new Map([["tools.saw", false]]), checked: new Map() }
    check(MenuModel.menuRows(hidden, "root", no).map(row => row.key).join() === "bench", "a menu with nothing to show is not shown")

    script.command = ["bash", "-c", MenuModel.guardScript(catalog(
      '{ "leaves": { "when": "exit 1", "action": "a" }, "sets": { "when": "left=1; exit 0", "action": "a" }, "here": { "when": "[[ -z ${left-} ]]", "action": "a" }, '
      + '"broken": { "when": "((( ", "action": "a" }, "it\'s": { "checked": "true", "action": "a" } }'), MenuModel.noAnswers())]
    script.running = true
  }

  Process {
    id: script
    stdout: StdioCollector {
      onStreamFinished: {
        const heard = MenuModel.readAnswers(text)
        test.check(Array.from(heard.when).map(answer => answer.join("=")).join() === "leaves=false,sets=true,here=true,broken=false" && heard.checked.get("it's") === true,
          "each when: answers for its own row alone, one that exits or that bash cannot read too (" + text.trim().split("\n").join(", ") + ")")
        test.chooser()
      }
    }
  }

  // --------------------------------------------------------------- the chooser

  ChooserRequest { id: request }

  // Two commands that wait, as nova-menu-select does.
  Process {
    id: waits
    command: ["bash", "-c", 'cd "$1" && mkfifo one two && exec 3<>one 4<>two && echo ready; read -ru 3 pick; echo "one:$pick"; read -ru 4 pick; echo "two:$pick"', "bash", test.home]
    property var said: []
    stdout: SplitParser { onRead: line => waits.said = waits.said.concat([line]) }
  }

  function chooser() {
    const rows = MenuModel.choiceRows(["Plain", "G\tWith a glyph", "G\tWith a line\tthe line", "Plain"], "")
    check(rows.map(row => [row.glyph, row.label, row.line, row.item.pick].join("|")).join("; ") === "|Plain||Plain; G|With a glyph||With a glyph; G|With a line|the line|With a line\tthe line; |Plain||Plain"
      && new Set(rows.map(row => row.key)).size === 4, "the chooser's options: a label, a glyph before it, a line under it")
    check(MenuModel.choiceRows(["One", "Two\tx", "G\tThree\tone more"], "one").length === 2, "a search finds them by label and line")

    waits.running = true
    waiter.when(() => waits.said.length === 1, "two commands wait", () => {
      request.begin(home + "/one")
      request.begin(home + "/two")
      waiter.when(() => waits.said.length === 2, "the first is answered when another comes", () => {
        check(waits.said[1] === "one:", "a chooser another takes the place of has no pick")
        request.finish("a 'pick' \\n \"here\"")
        request.finish("another")
        waiter.when(() => waits.said.length === 3, "the second is answered", () => {
          check(waits.said[2] === "two:a 'pick' \\n \"here\"", "a pick reaches the command that waits as it is, once (" + waits.said[2] + ")")
          request.begin(home + "/gone")
          request.finish("x")
          console.log("DONE")
          Qt.quit()
        })
      })
    })
  }
}
