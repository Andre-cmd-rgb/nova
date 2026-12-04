// platform: wayland
// quickshell: desktop-entry-watch.patch
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/menu"
import "services"

// The menu's apps as the shell reads them, from desktop entries in the
// scratch home's ~/.local/share: each tool that Nova's launcher.hides names
// stays out of the menu, Limine's snapshot restore among them; a search for
// "app" lists the App Center once, its own entry with the line Apps, where
// on Andre's P1 on 12-03 it listed it twice (and Limine's restore); two apps
// of one name that run two programs both stay, and two entries of one
// program are one row. The entries are written into a folder made after
// Quickshell started, which Arch's 0.3.2 never watches: the test needs
// Nova's Quickshell (packaging/quickshell/desktop-entry-watch.patch).
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property string plugins: Quickshell.env("TEST_PLUGINS")
  property var library: null
  property var menu: null
  property Item stage: Item {}

  FileView {
    id: hides
    path: test.plugins + "/../../default/launcher.hides"
    blockLoading: true
  }

  // The IDs launcher.hides names.
  readonly property var hidden: hides.text().split("\n").map(line => line.replace(/(^|\s)#.*/, "").trim()).filter(Boolean)

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  // <then> once <ready> holds, looked at every 100 ms; <what> fails after
  // <seconds>.
  function when(ready, seconds, what, then) {
    waiter.ready = ready
    waiter.then = then
    waiter.what = what
    waiter.left = seconds * 10
    waiter.restart()
  }

  Timer {
    id: waiter
    property var ready: null
    property var then: null
    property string what: ""
    property int left: 0
    interval: 100
    repeat: true
    onTriggered: {
      if (ready()) {
        stop()
        then()
      } else if (--left <= 0) {
        stop()
        test.check(false, what)
        test.finish()
      }
    }
  }

  // The entries: a tool of each ID launcher.hides names, Limine's restore
  // as limine-snapper-sync installs it, the App Center's own as Nova
  // installs it, two apps called Nova Notes, one program with two entries,
  // one shown and one NoDisplay entry to know the lists are read; and
  // Nova's menu.
  Process {
    id: write
    command: ["bash", "-c", [
      'set -e; apps=$HOME/.local/share/applications; mkdir -p "$apps"',
      'entry() { local id=$1; shift; printf "[Desktop Entry]\\nType=Application\\n" >"$apps/$id.desktop"; printf "%s\\n" "$@" >>"$apps/$id.desktop"; }',
      'for id in "${@:2}"; do entry "$id" "Name=Tool $id" "Exec=nova-test-tool-$id" "Icon=utilities-terminal"; done',
      'entry limine-snapper-restore Name=Limine-snapper-restore "Comment=Restore a selected system snapshot." '
        + '"Keywords=snapshot;restore;rollback;recovery;backup;btrfs;subvolume;snapper;limine;boot;bootloader;" Icon=LimineSnapperSync Exec=limine-snapper-restore Terminal=false Categories=Utility',
      'cp "$1/applications/nova-app-store.desktop" "$apps/"',
      // Nova's menu as the user's: the menu finds Nova's by NOVA_PATH, which
      // a test has not got.
      'mkdir -p "$HOME/.config/nova" && cp "$1/nova/default/menu.jsonc" "$HOME/.config/nova/"',
      'entry nova-test-notes-a "Name=Nova Notes" "Exec=nova-test-notes-a %U" Icon=nova-test-a',
      'entry nova-test-notes-b "Name=Nova Notes" "Exec=nova-test-notes-b %U" Icon=nova-test-b',
      'entry nova-test-pad "Name=Nova Pad" "Exec=/usr/bin/nova-test-pad %F" Icon=nova-test-pad "GenericName=Text Editor"',
      'entry nova-test-pad-again "Name=Nova Pad" "Exec=nova-test-pad"',
      'entry nova-test-shown "Name=Nova Shown" Exec=nova-test-shown',
      'entry nova-test-nodisplay "Name=Nova Not Shown" Exec=nova-test-nodisplay NoDisplay=true'
    ].join("\n"), "bash", test.plugins + "/../../.."].concat(test.hidden)
    onExited: test.start()
  }

  Component {
    id: madeLibrary
    AppLibrary {}
  }

  Component {
    id: madeMenu
    Menu {}
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(() => write.running = true)

  function start() {
    // Each ID under a line of its own that says why, which a shell that
    // reads every line as an ID takes for one no entry has.
    const lines = hides.text().split("\n")
    const unexplained = lines.filter((line, at) => line.trim() && !line.trim().startsWith("#") && !(at > 0 && /^#\s*\S/.test(lines[at - 1])))
    check(hidden.includes("limine-snapper-restore") && hidden.includes("cups") && !hidden.some(id => /\s|#/.test(id))
      && hidden.length === lines.filter(line => /^[^#\s]+$/.test(line)).length && unexplained.length === 0,
      "launcher.hides names Limine's restore among its tools, an ID a line, each under a line that says why (" + unexplained.join("; ") + ")")
    library = madeLibrary.createObject(stage, { novaPath: plugins + "/../.." })
    const ids = () => library.sortedEntries().map(row => String(row.entry.id))
    when(() => library.hiddenHere["nova-test-nodisplay"] === true && Object.keys(library.hiddenByNova).length === hidden.length
      && ids().includes("nova-test-shown"), 10, "the library reads the entries and launcher.hides", () => {
        const listed = ids()
        const shown = hidden.filter(id => listed.includes(id))
        check(shown.length === 0 && listed.includes("nova-app-store"),
          "every entry launcher.hides names is out of the menu, and the App Center's is in (shown: " + shown.join(" ") + ")")
        search()
      })
  }

  function search() {
    menu = madeMenu.createObject(stage, { shell: { appLibrary: library } })
    menu.open("{}")
    when(() => menu.ready, 10, "the menu reads its files", () => {
      menu.filter("app")
      const rows = menu.rows
      const keys = rows.map(row => row.key)
      const center = rows.filter(row => row.label === "App Center")
      check(keys[0] === "apps" && center.length === 1 && center[0].key === "apps.nova-app-store" && center[0].line === "Apps"
        && center[0].section === "deeper" && !keys.includes("store") && !keys.includes("apps.limine-snapper-restore"),
        "a search for app lists Apps, then the App Center once, its entry under the divider, and no Limine (" + keys.join(", ") + ")")
      menu.filter("nova notes")
      const notes = menu.rows.map(row => row.key).join(",")
      check(notes === "apps.nova-test-notes-a,apps.nova-test-notes-b", "two apps of one name that run two programs are both listed (" + notes + ")")
      menu.filter("nova pad")
      const pads = menu.rows.map(row => row.key + "|" + row.appIcon).join(",")
      check(pads === "apps.nova-test-pad|nova-test-pad", "two entries of one program are one row, the one with the icon (" + pads + ")")
      menu.filter("")
      menu.go("apps", true)
      const pad = menu.rows.filter(row => row.label === "Nova Pad").map(row => row.key).join(",")
      check(pad === "apps.nova-test-pad", "and the Apps menu lists it once (" + pad + ")")
      menu.close()
      finish()
    })
  }
}
