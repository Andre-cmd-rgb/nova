// platform: wayland
// on Arch's Quickshell: DesktopEntries is first asked for once the folder of entries is there, and it watches the folders there as it starts
import QtQuick
import Quickshell
import Quickshell.Io
import "services"

// The menu's app library: the entries this desktop hides and those that ask
// for the discrete GPU, from one read of them, and an app's icon found
// though its package writes the icon after the entry, with nothing asked of
// the library (the menu no longer looks for icons as it opens); and an
// entry rewritten as it was, which Quickshell reads all the entries again
// for (and a file renamed in the home, which only Arch's 0.3.2 does:
// packaging/quickshell/desktop-entry-watch.patch), asking nothing of it, and
// a new entry after them, which does. The apps are in the scratch home's
// ~/.local/share, which Quickshell's DesktopEntries reads and watches.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property string apps: home + "/.local/share/applications"
  readonly property string iconDir: home + "/.local/share/icons/hicolor/scalable/apps"
  property var library: null
  property int iconSearches: 0
  property Item stage: Item {}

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

  Process {
    id: write
    property var then: null
    onExited: if (then) then()
  }

  function shell(script, then) {
    write.then = then
    write.command = ["bash", "-c", script, "bash", apps, iconDir]
    write.running = true
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(begin)

  function begin() {
    shell('mkdir -p "$1" "$2"\n'
      + 'printf "[Desktop Entry]\\nType=Application\\nName=Shown\\nExec=true\\nIcon=nova-shown\\n" >"$1/nova-shown.desktop"\n'
      + 'printf "[Desktop Entry]\\nType=Application\\nName=Hidden\\nExec=true\\nNoDisplay=true\\n" >"$1/nova-hidden.desktop"\n'
      + 'printf "[Desktop Entry]\\nType=Application\\nName=Game\\nExec=true\\nPrefersNonDefaultGPU=true\\nIcon=nova-sized\\n" >"$1/nova-game.desktop"\n'
      // An app whose icon comes with a theme installed later, alone.
      + 'printf "[Desktop Entry]\\nType=Application\\nName=Themed\\nExec=true\\nIcon=nova-themed\\n" >"$1/nova-themed.desktop"\n'
      + 'printf "<svg/>" >"$2/nova-shown.svg"\n'
      + 'printf "<svg/>" >"$2/nova-unnamed.svg"\n'
      // An icon in PNGs alone, the small one found first or not: the biggest is taken.
      + 'for s in 16 128 22; do mkdir -p "$2/../../${s}x${s}/apps"; printf png >"$2/../../${s}x${s}/apps/nova-sized.png"; done', start)
  }

  Component {
    id: made
    AppLibrary {}
  }

  function start() {
    library = made.createObject(stage, { novaPath: Quickshell.env("TEST_PLUGINS") + "/../..", systemIcons: home + "/.local/share/icons" })
    library.iconFilesChanged.connect(() => iconSearches++)
    when(() => library.hiddenHere["nova-hidden"] === true && library.prefersDiscrete["nova-game"] === true
      && library.iconFiles["nova-shown"] !== undefined, 10, "the library reads the entries and the icons", read)
  }

  function read() {
    check(library.hiddenHere["nova-shown"] !== true && library.hiddenHere["nova-game"] !== true && library.prefersDiscrete["nova-hidden"] !== true,
      "one read of the entries gives both lists, each with its own entries")
    check(String(library.iconSource("nova-shown")).endsWith("/hicolor/scalable/apps/nova-shown.svg"), "an entry's icon is the file found for it")
    check(String(library.iconSource("nova-sized")).endsWith("/hicolor/128x128/apps/nova-sized.png"), "of an icon's PNGs alone, the biggest")
    // No file is no icon, never a name handed to the theme, which draws one
    // it cannot find as a checkerboard; the menu draws the app's initial.
    check(library.iconSource("nova-no-such-icon") === "", "an icon name with no file is no icon")
    check(library.iconSource("") === "", "an entry with no icon has none")
    // The shell keeps the files of the names its entries give, not one for
    // every icon on disk (4,070 on the P1, for some forty names).
    check(library.iconFiles["nova-unnamed"] === undefined, "an icon no entry names is not kept")
    // An install: the entry, and its icon two seconds later, as a package
    // with much between its applications and its icons writes them.
    const before = iconSearches
    shell('printf "[Desktop Entry]\\nType=Application\\nName=Late\\nExec=true\\nIcon=nova-late\\n" >"$1/nova-late.desktop"\n'
      + 'sleep 2; printf "<svg/>" >"$2/nova-late.svg"', () => {
      when(() => library.iconFiles["nova-late"] !== undefined, 15,
        "an icon written two seconds after its entry is found, with nothing asked of the library", () => {
          check(String(library.iconSource("nova-late")).endsWith("/nova-late.svg"), "an icon written after its entry is drawn")
          check(iconSearches - before <= 3, "an install is a few icon searches, not one a change (" + (iconSearches - before) + ")")
          themeAlone()
        })
    })
  }

  // An icon theme installed on its own, with the icon of an app there
  // already: a folder beside the others, and no entry changes (the folder
  // watched is this test's own, for /usr/share/icons).
  function themeAlone() {
    shell('mkdir -p "$2/../../../NovaTheme/apps" && printf "<svg/>" >"$2/../../../NovaTheme/apps/nova-themed.svg"', () => {
      when(() => library.iconFiles["nova-themed"] !== undefined, 10,
        "an icon theme installed alone is found, with no entry changed", () => {
          check(true, "an icon theme installed alone is found, with no entry changed")
          unchanged()
        })
    })
  }

  // Quickshell reads every entry again at any change in a folder of them, as
  // an app rewriting its entry as it was (Claude Code's URL handler, at each
  // start); Arch's 0.3.2 also at one above, the home included, as an app
  // saving a file of its own there by a rename. The apps are the same:
  // Quickshell sends no change, and the library asks nothing again, no
  // search and no new list for the menu. (253 such readings in seven hours
  // of a session, on Arch's build, cost the library nothing.) A new entry
  // written after them is how the test knows Quickshell has read them all:
  // it reads the folders one scan at a time, each after the one before, so
  // a change it sent for a rewrite comes before the new entry.
  property bool markerSeen: false
  property int changesBefore: 0
  property int listsSent: 0
  property int entrySearches: 0
  property int listsBefore: 0
  property int searchesBefore: 0

  function unchanged() {
    library.appsChanged.connect(() => listsSent++)
    library.hiddenHereChanged.connect(() => entrySearches++)
    DesktopEntries.applications.valuesChanged.connect(sent)
    shell('for i in 1 2 3; do\n'
      + '  printf "[Desktop Entry]\\nType=Application\\nName=Shown\\nExec=true\\nIcon=nova-shown\\n" >"$1/nova-shown.desktop.new" && mv "$1/nova-shown.desktop.new" "$1/nova-shown.desktop"\n'
      + '  printf "{}" >"$HOME/.state.json.new" && mv "$HOME/.state.json.new" "$HOME/.state.json"\n'
      + '  sleep 0.3\n'
      + 'done\n'
      + 'printf "[Desktop Entry]\\nType=Application\\nName=Marker\\nExec=true\\n" >"$1/nova-marker.desktop"', () => {
      when(() => markerSeen, 10, "an entry written after the rewrites is listed", () => {
        check(changesBefore === 0 && listsBefore === 0 && searchesBefore === 0,
          "an entry rewritten as it was, or a file renamed in the home, asks nothing of the library ("
          + changesBefore + " changes, " + listsBefore + " lists, " + searchesBefore + " searches)")
        check(library.sortedEntries().some(row => row.entry.id === "nova-shown"), "the rewritten entry is still listed")
        when(() => listsSent > 0, 10, "the new entry is a new list for the menu", () => {
          check(library.sortedEntries().some(row => row.entry.id === "nova-marker"), "the new entry is listed")
          finish()
        })
      })
    })
  }

  // What the library has done is taken as Quickshell sends the new entry,
  // before the library hears of it. (DesktopEntries is first asked for here,
  // as in the library, once the folder of entries is there: Arch's
  // Quickshell watches only the folders there as it starts; Nova's also
  // watches one made later.)
  function sent() {
    if (markerSeen) return
    if ((DesktopEntries.applications.values || []).some(entry => entry.id === "nova-marker")) {
      listsBefore = listsSent
      searchesBefore = entrySearches
      markerSeen = true
    } else {
      changesBefore++
    }
  }
}
