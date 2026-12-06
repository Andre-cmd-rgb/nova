import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import "AppSearch.js" as AppSearch

// The menu's apps: the desktop entries its Apps list shows, the icon drawn
// for each, and launching or removing one. Two lists of desktop IDs keep an
// entry out: Nova's launcher.hides, the tools of its own packages that are
// not apps, and the entries this desktop does not list (the scan, below).
// The lists and the icons are found again when the entries change (an
// install or a removal), and the icons when an icon theme is installed or
// removed, never as the menu opens.
// shell.qml makes one; the menu reaches it as shell.appLibrary.
Item {
  id: library

  // Sent when what the Apps list holds may have changed: entries came or
  // went, or a list of IDs to leave out was read again.
  signal appsChanged()

  // Where Nova is installed (a test sets its own).
  property string novaPath: Quickshell.env("NOVA_PATH")

  // The two lists of IDs to leave out, each as { id: true }.
  property var hiddenByNova: ({})
  property var hiddenHere: ({})
  // The IDs whose entries ask for the discrete GPU, as { id: true }.
  property var prefersDiscrete: ({})

  // Icon name to file, for the icons the entries name. Qt reads the icon
  // theme once, when the shell starts, and never sees an icon installed
  // later; this, found again whenever the apps or the icon themes change, is
  // how a new app's icon still shows. Each change is a new object, so that
  // every binding on iconSource() reads it again. It is every icon theme's,
  // whichever is set, so a change of theme changes nothing here.
  property var iconFiles: ({})

  function entryName(entry) {
    return AppSearch.entryName(entry)
  }

  function entrySubtext(entry) {
    return AppSearch.entrySubtext(entry)
  }

  // The rows the Apps list shows, in its order (AppSearch.sortedEntries).
  function sortedEntries() {
    return AppSearch.sortedEntries(DesktopEntries.applications.values || [], function(entry) {
      var id = String(entry && entry.id || "")
      return library.hiddenByNova[id] === true || library.hiddenHere[id] === true
    })
  }

  // What to draw for an entry's Icon: a URL as it is, a path as a URL, and
  // an icon name as the file found for it. No icon, or a name with no file,
  // is "", which the menu draws as the app's initial on a tile, as the App
  // Center does. Only files found count: an icon name handed to the theme
  // (image://icon/) that the theme then cannot draw shows as Quickshell's
  // checkerboard, as Hardware Locality's did, and the theme can answer an
  // app's name with an action's icon ("zoom").
  function iconSource(icon) {
    var name = String(icon || "")
    if (!name) return ""
    if (/^(file|image):\/\//.test(name)) return name
    if (name[0] === "/") return Util.fileUrl(name)
    // A file is a string: a name such as "constructor" finds the object's
    // own function, never a file.
    var file = iconFiles[name]
    return typeof file === "string" ? Util.fileUrl(file) : ""
  }

  // Straight to nova-launch, which finds the entry (AppSearch.launchWords): a
  // login shell and gtk-launch in between cost 12 ms and 30 ms of each
  // launch, and the session's environment is the shell's already, as it is
  // for the apps Hyprland's keys start.
  function launch(appId, label) {
    var words = AppSearch.launchWords(appId, prefersDiscrete[String(appId || "").replace(/\.desktop$/, "")] === true)
    if (words.length === 0) return
    launchWatch.begin(label)
    Quickshell.execDetached(words)
  }

  function remove(appId, label) {
    if (appId) Util.execArgv(["nova-remove-launcher-entry", String(appId), String(label || appId)])
  }

  // A desktop ID a line, as { id: true }; an ID may end in .desktop.
  function idSet(lines) {
    var ids = ({})
    for (var line of String(lines || "").split("\n")) {
      var id = line.trim().replace(/\.desktop$/, "")
      if (id) ids[id] = true
    }
    return ids
  }

  // ------------------------------------------------------- the scan

  // nova-app-library (src/shell/app-library), installed beside this file:
  // the entries this desktop leaves out, for this session's desktop names,
  // those that ask for the discrete GPU (PrefersNonDefaultGPU), and the file
  // of each icon the entries name, in one run that reads the entries,
  // pacman's database and the icon folders, and answers in JSON with only
  // those. It stood in on 12-07 for a bash script (74 ms on the P1) and a
  // find of every app and device icon on disk (68 ms, 4,070 lines the shell
  // sorted through on its own thread, for the forty-odd names it looks up):
  // docs/performance.md, "The menu's apps". (A test sets its own.)
  property string scanner: novaPath + "/shell/services/app-library"

  // The icon names the entries give that a file could have, each once, as
  // the scanner takes them: each ended by a NUL, an empty one the last.
  function iconNames() {
    var seen = new Set()
    var names = ""
    for (var entry of DesktopEntries.applications.values || []) {
      var name = String(entry && entry.icon || "")
      if (!name || name.indexOf("/") >= 0 || name.indexOf("\0") >= 0 || seen.has(name)) continue
      seen.add(name)
      names += name + "\0"
    }
    return names + "\0"
  }

  // Asked for while it runs, it runs once more when it ends, as the run
  // under way may have read the entries before the change that asked.
  Process {
    id: scan

    property bool askedAgain: false

    command: {
      var names = [Quickshell.env("XDG_CURRENT_DESKTOP"), Quickshell.env("XDG_SESSION_DESKTOP"), Quickshell.env("DESKTOP_SESSION")]
      return [library.scanner, names.filter(Boolean).join(":")]
    }
    // The names go in as it starts; it reads them up to the empty one, so
    // stdin stays open.
    stdinEnabled: true
    onStarted: write(library.iconNames())
    // Read whole before exited is said (Quickshell's Process).
    stdout: StdioCollector {}
    onExited: function(exitCode) {
      var rerun = askedAgain
      askedAgain = false
      if (exitCode === 0) library.take(stdout.text)
      if (rerun) running = true
    }
  }

  function request() {
    if (scan.running) scan.askedAgain = true
    else scan.running = true
  }

  // The scan's answer. One that is not one changes nothing; a list or the
  // icons as they were are left as they are, so that nothing bound to them
  // is worked out again, and the menu is not told.
  function take(text) {
    var answer
    try {
      answer = JSON.parse(text)
    } catch (e) {
      return
    }
    if (!answer || !Array.isArray(answer.hidden) || !Array.isArray(answer.discrete)
        || !answer.icons || typeof answer.icons !== "object" || Array.isArray(answer.icons)) return
    var hidden = idsOf(answer.hidden)
    var discrete = idsOf(answer.discrete)
    var changed = false
    if (!same(hidden, hiddenHere)) {
      hiddenHere = hidden
      changed = true
    }
    if (!same(discrete, prefersDiscrete)) {
      prefersDiscrete = discrete
      changed = true
    }
    if (!same(answer.icons, iconFiles)) iconFiles = answer.icons
    if (changed) appsChanged()
  }

  // IDs as { id: true }.
  function idsOf(list) {
    var ids = ({})
    for (var id of list) {
      if (typeof id === "string" && id) ids[id] = true
    }
    return ids
  }

  // Whether two objects have the same keys, each with the same value.
  function same(a, b) {
    var keys = Object.keys(a)
    if (keys.length !== Object.keys(b).length) return false
    return keys.every(function(key) { return Object.prototype.hasOwnProperty.call(b, key) && b[key] === a[key] })
  }

  // An install changes many entries at once, and a package writes its
  // icons after its entries (applications comes before icons in it), or a
  // slow one between two: the scan runs as the entries change, again a
  // while after, and once more well after the last change.
  Timer {
    id: scanSoon
    interval: 750
    onTriggered: library.request()
  }

  Timer {
    id: scanLater
    interval: 10000
    onTriggered: library.request()
  }

  // An icon theme a package installs or removes, with no entry changing, is
  // a folder come or gone in /usr/share/icons: the icons are found again
  // then, and once more when a big theme has had time to unpack. The watch
  // sees that folder's own entries, not those deeper in, and those of
  // /usr/share beside it, which change only as packages do. ~/.local/share
  // changes all the time (each file a GTK app opens), so a theme put in
  // ~/.local/share/icons by hand is found at the next install or start.
  // (A test sets its own folder.)
  property string systemIcons: "/usr/share/icons"

  FileView {
    path: library.systemIcons
    preload: false
    watchChanges: true
    printErrors: false
    onFileChanged: {
      if (!library.searched) return
      scanSoon.restart()
      scanLater.restart()
    }
  }

  // The scan waits for the entries: there is nothing to leave out or draw
  // before there is one, and the entries' first reading, as the shell
  // starts, would have it run a second time. Each change after the first
  // reading is an install or a removal.
  property bool searched: false

  function search() {
    request()
    if (searched) {
      scanSoon.restart()
      scanLater.restart()
    }
    searched = true
  }

  // Quickshell says so once for each entry it adds, many in one turn as it
  // reads them: the scan and the menu's list are made once for them all,
  // the turn after.
  function entriesChanged() {
    search()
    appsChanged()
  }

  Connections {
    target: DesktopEntries.applications
    function onValuesChanged() {
      Qt.callLater(library.entriesChanged)
    }
  }

  WatchedFile {
    path: library.novaPath + "/default/launcher.hides"
    onLoaded: library.readNovaHides(text())
    onLoadFailed: library.readNovaHides("")
  }

  // launcher.hides: an ID a line, and lines of # that say why.
  function readNovaHides(text) {
    hiddenByNova = idSet(String(text || "").split("\n").map(function(line) { return line.replace(/(^|\s)#.*/, "") }).join("\n"))
    appsChanged()
  }

  Component.onCompleted: {
    if ((DesktopEntries.applications.values || []).length > 0) search()
  }

  // ------------------------------------------------------- launch feedback

  // The shell (shell.qml hands it), whose OSD shows a launch slow to show.
  property var shell: null

  // An OSD for a launch slow to show: up when no window has opened or taken
  // the focus two seconds after it, and down once one does, or fifteen
  // seconds after it. It is shown with no time limit, so only end() takes
  // it down, also after a later launch. The shell's own OSD, called up and
  // put away here: `nova-shell osd` was a program started each time, to
  // reach this same shell through its IPC socket.
  QtObject {
    id: launchWatch

    property int windowsBefore: 0
    property var focusBefore: null
    property string osdText: ""
    property bool osdUp: false

    function windowCount() {
      try {
        return ToplevelManager.toplevels.values.length
      } catch (e) {
        return 0
      }
    }

    function windowCame() {
      return windowCount() > windowsBefore || ToplevelManager.activeToplevel !== focusBefore
    }

    function watching() {
      return osdWait.running || giveUp.running || osdUp
    }

    function begin(name) {
      windowsBefore = windowCount()
      focusBefore = ToplevelManager.activeToplevel
      osdText = "Launching " + String(name || "application") + "…"
      osdWait.restart()
      giveUp.restart()
    }

    function end() {
      osdWait.stop()
      giveUp.stop()
      if (!osdUp) return
      osdUp = false
      if (library.shell) library.shell.hide("nova.osd")
    }

    function check() {
      if (watching() && windowCame()) end()
    }

    property Timer osdWait: Timer {
      interval: 2000
      onTriggered: {
        if (launchWatch.windowCame()) return
        launchWatch.osdUp = true
        if (library.shell) library.shell.summon("nova.osd", JSON.stringify({ icon: "󱓞", message: launchWatch.osdText, duration: 0 }))
      }
    }

    property Timer giveUp: Timer {
      interval: 15000
      onTriggered: launchWatch.end()
    }
  }

  Connections {
    target: ToplevelManager.toplevels
    function onValuesChanged() { launchWatch.check() }
  }

  Connections {
    target: ToplevelManager
    function onActiveToplevelChanged() { launchWatch.check() }
  }
}
