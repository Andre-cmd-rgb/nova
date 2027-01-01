// platform: wayland
// warns: QWaylandTextInputv3
// stub: bin/nova-launch record
// stub: bin/nova-power-profile nova-power-profile
// stub: bin/nova-remove-launcher-entry record
// on Arch's Quickshell: the menu reads the entries itself (nova-app-library)
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/menu"

// The menu's apps and files, from the program that reads them: an app
// installed while the shell runs comes, into a folder that was not there too,
// and one taken away goes, with nothing read again for other files; the files
// of the home folder; an app started and uninstalled from the menu; a launch
// slow to show a window says so; and Return pressed before what was typed is
// found opens that, and nothing else, however slow the disk is.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  property var osd: []

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  Waiter { id: waiter; seconds: 12 }

  MenuApps {
    id: library
    scanner: Quickshell.env("TEST_PLUGINS") + "/../services/app-library"
    shell: ({
      summon: (id, payload) => test.osd = test.osd.concat([JSON.parse(payload).message]),
      hide: id => test.osd = test.osd.concat(["gone"])
    })
  }
  property int reads: 0
  Connections {
    target: library
    function onAnswerChanged() { test.reads++ }
  }

  Component {
    id: made
    Menu {}
  }
  property var menu: null
  property Item stage: Item {}

  function names() { return library.apps.map(app => app.name) }

  Process {
    id: bash
    property var then: null
    onExited: then()
  }

  function run(script, then) {
    bash.then = then
    bash.command = ["bash", "-c", 'set -e; apps=$HOME/.local/share/applications; entry() { mkdir -p "$apps"; printf "[Desktop Entry]\\nType=Application\\nName=%s\\nExec=true %s\\n" "$2" "$1" >"$apps/$1.desktop"; }; ' + script]
    bash.running = true
  }

  FileView { id: callsFile; path: test.home + "/stub-calls"; blockAllReads: true; printErrors: false }
  function calls() {
    callsFile.reload()
    return callsFile.text().trim().split("\n").filter(call => call && !call.startsWith("nova-power-profile"))
  }

  Component.onCompleted: waiter.when(() => library.answer !== "", "the apps are read as the shell starts", first)

  function first() {
    check(!names().includes("Nova Test"), "no app of the test's yet")
    // ~/.local/share is not there: the first app of a fresh home.
    run('entry nova-test "Nova Test"', () => waiter.when(() => names().includes("Nova Test"), "an app installed into a folder that was not there comes", second))
  }

  function second() {
    run('entry nova-other "Nova Other"; mkdir -p ~/Applications; printf "#!/bin/sh\\n" >~/Applications/Tool-1.2-x86_64.AppImage; chmod +x ~/Applications/*', () =>
      waiter.when(() => names().includes("Nova Other") && names().includes("Tool"), "the next app comes too, and an AppImage", () => {
        run('rm "$apps/nova-other.desktop"', () => waiter.when(() => !names().includes("Nova Other"), "an app taken away goes", quiet))
      }))
  }

  function quiet() {
    const before = reads
    const list = library.apps
    run('touch "$HOME/.local/share/recently-used.xbel" "$HOME/note"; entry nova-test "Nova Test"', () =>
      waiter.stays(() => reads === before && library.apps === list, "a file saved beside them, or an entry written again as it was, changes no list", menus))
  }

  function menus() {
    run('mkdir -p ~/.config/nova; echo \'{"apps": {"label": "Apps"}}\' >~/.config/nova/menu.jsonc', opens)
  }

  function opens() {
    menu = made.createObject(stage, { shell: { appLibrary: library } })
    menu.open("{}")
    waiter.when(() => menu.ready, "the menu reads its files", () => {
      menu.filter("nova test")
      check(menu.rows[0] && menu.rows[0].label === "Nova Test" && menu.rows[0].line === "App", "an app is found by its name")
      menu.take(0)
      waiter.when(() => calls().length === 1, "Return opens it", () => {
        check(calls()[0] === "nova-launch -- nova-test.desktop" && !menu.opened, "by its entry, and the menu closes (" + calls()[0] + ")")
        slow()
      })
    })
  }

  // No window comes: two seconds on, the shell says what is starting; the
  // window puts that away.
  function slow() {
    const asked = Date.now()
    check(osd.length === 0, "nothing is said at once")
    waiter.when(() => osd.length === 1, "a launch slow to show says so", () => {
      check(osd[0] === "Opening Nova Test…" && Date.now() - asked > 1500, "what is opening, after a moment")
      appWindow.visible = true
      waiter.when(() => osd.length === 2, "until a window comes", uninstall)
    })
  }

  FloatingWindow {
    id: appWindow
    visible: false
    implicitWidth: 100
    implicitHeight: 100
  }

  function key(code, text) { return { key: code, modifiers: Qt.NoModifier, text: text || "" } }

  function uninstall() {
    appWindow.visible = false
    menu.open("{}")
    menu.filter("tool")
    menu.press(key(Qt.Key_Delete))
    check(menu.rows[0].label === "Tool" && menu.asking === null, "an AppImage, a file, is not uninstalled from here")
    menu.filter("nova test")
    menu.press(key(Qt.Key_Delete))
    check(menu.asking && menu.asking.label === "Nova Test", "Delete on an app asks first")
    const question = Array.from(menu.data).map(object => object.question).find(Boolean)
    waiter.when(() => question.width === 1280 && question.height === 720, "over the whole screen, as a short menu has no room for it", () => {
      menu.press(key(Qt.Key_Escape))
      check(menu.asking === null && menu.opened && calls().length === 1, "Escape keeps it")
      menu.press(key(Qt.Key_Delete))
      check(menu.press(key(Qt.Key_X, "x")) && menu.typed === "nova test", "what is typed meanwhile goes nowhere")
      menu.press(key(Qt.Key_Return, "\r"))
      uninstalls()
    })
  }

  function uninstalls() {
    waiter.when(() => calls().length === 2, "Return uninstalls it", () => {
      check(calls()[1] === "nova-remove-launcher-entry nova-test Nova Test", "by its entry (" + calls()[1] + ")")
      run('mkdir -p ~/Documents/"Tax 2026" ~/.hidden ~/node_modules/x; touch ~/Documents/"Tax 2026"/"Tax return.pdf" ~/Documents/"Covid-19 pass.pdf" ~/Documents/Recipe.txt ~/.hidden/taxi ~/node_modules/x/tax', files)
    })
  }

  // ----------------------------------------------------------------- files

  function found() { return menu.rows.filter(row => row.kind === "file").map(row => row.label + " in " + row.line) }

  function files() {
    menu.open("{}")
    menu.filter("ta")
    check(!menu.waiting, "two letters look for no files")
    menu.filter("tax")
    waiter.when(() => found().length > 0, "the files of the home folder are found", () => {
      check(found().slice().sort().join("; ") === "Tax 2026 in ~/Documents; Tax return.pdf in ~/Documents/Tax 2026", "by name, none hidden and none of a program's own (" + found().join("; ") + ")")
      const lit = menu.rows[menu.cursor]
      check(menu.cursor === 0 && lit.kind !== "file" || menu.rows.every(row => row.kind === "file"), "after everything else")
      menu.filter("tax return")
      waiter.when(() => found().length === 1, "more words narrow them", () => {
        menu.take(menu.rows.findIndex(row => row.kind === "file"))
        waiter.when(() => calls().length === 3, "Return opens the file", () => {
          check(calls()[2] === "nova-launch -- xdg-open " + home + "/Documents/Tax 2026/Tax return.pdf", "with its app (" + calls()[2] + ")")
          nothing()
        })
      })
    })
  }

  function nothing() {
    menu.open("{}")
    menu.filter("zzzzzz")
    waiter.when(() => menu.rows.length === 1, "where nothing is found", () => {
      check(menu.rows[0].line === "App Center" && menu.rows[0].label === "Look for “zzzzzz”" && menu.rows[0].item.run[menu.rows[0].item.run.length - 1] === '{"search":"zzzzzz"}', "the App Center is asked")
      menu.filter("zzzzzzz")
      check(menu.rows.length === 1 && menu.rows[0].label === "Look for “zzzzzzz”", "and with more letters still, without a blink")
      signs()
    })
  }

  // A name like a sum.
  function signs() {
    menu.filter("covid-19")
    waiter.when(() => found().length === 1, "a file with a number and a sign in its name is found", () => {
      check(menu.rows[0].label === "Covid-19 pass.pdf", "as any other (" + found().join("; ") + ")")
      menu.filter("covid-20")
      waiter.when(() => menu.rows.length === 1 && menu.rows[0].line === "App Center", "and where there is none the App Center is asked", soon)
    })
  }

  // ------------------------------------------------ Return before the results

  function enter() { menu.press(key(Qt.Key_Return, "\r")) }

  function soon() {
    menu.filter("tax return")
    check(menu.rows.length === 0 && menu.waiting, "a file is a moment coming")
    enter()
    waiter.when(() => calls().length === 4, "Return pressed before a file is found opens it", () => {
      check(calls()[3].endsWith("/Tax return.pdf") && !menu.opened, "once it is (" + calls()[3] + ")")
      menu.open("{}")
      menu.filter("nowhere")
      enter()
      waiter.when(() => menu.rows.length === 1, "where nothing is found", () =>
        waiter.stays(() => menu.opened && menu.rows.length === 1, "it does not go to the App Center by itself", slowDisk))
    })
  }

  // The home folder on a disk that takes long: the program has read only some
  // of it, and the rest once ~/read is there. So for the apps.
  function slowDisk() {
    menu.close()
    const slow = '#!/bin/bash\nuntil_read() { until [ -e ~/read ]; do sleep 0.05; done; }\n'
      + 'if [ "$1" != files ]; then until_read; exec "' + library.scanner + '" "$@"; fi\n'
      + 'while IFS= read -r query; do\n'
      + '  printf \'{"query":"%s","files":[],"done":false}\\n\' "$query"\n  until_read\n'
      + '  printf \'{"query":"%s","files":[{"path":"%s/Late letter.odt","folder":false}],"done":true}\\n\' "$query" "$HOME"\ndone\n'
    run("printf %s '" + slow.replace(/'/g, "'\\''") + "' >~/slow; chmod +x ~/slow", () => {
      late.active = true
      menu = made.createObject(stage, { shell: { appLibrary: late.item } })
      menu.open("{}")
      waiter.when(() => menu.ready, "the menu reads its files", () => {
        menu.filter("nova test")
        waiter.when(() => menu.reading, "the home folder takes long", () => {
          check(menu.rows.length === 0, "nothing is offered instead meanwhile")
          enter()
          menu.filter("letter")
          enter()
          waiter.stays(() => menu.opened && menu.rows.length === 0, "nor opened", () => {
            run("touch ~/read", () => waiter.when(() => calls().length === 5, "Return pressed meanwhile opens the file", () => {
              check(calls()[4] === "nova-launch -- xdg-open " + home + "/Late letter.odt", "once the disk has it (" + calls()[4] + ")")
              lateApps()
            }))
          })
        })
      })
    })
  }

  Loader {
    id: late
    active: false
    sourceComponent: MenuApps { scanner: test.home + "/slow" }
  }

  function lateApps() {
    late.active = false
    run("rm ~/read", () => {
      late.active = true
      menu = made.createObject(stage, { shell: { appLibrary: late.item } })
      menu.open("{}")
      waiter.when(() => menu.ready, "the menu reads its files", () => {
        menu.filter("no")
        enter()
        waiter.stays(() => menu.opened && menu.rows.length === 0, "apps not read yet are waited for", () => {
          menu.filter("nova test")
          enter()
          run("touch ~/read", () => waiter.when(() => calls().length === 6, "and Return pressed meanwhile opens one", () => {
            check(calls()[5] === "nova-launch -- nova-test.desktop", "once it is there (" + calls()[5] + ")")
            console.log("DONE")
            Qt.quit()
          }))
        })
      })
    })
  }
}
