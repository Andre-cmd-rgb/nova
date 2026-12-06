// on Arch's Quickshell: Quickshell reads no entry here; both scans read the files the test writes
import QtQuick
import Quickshell
import Quickshell.Io

// The menu's apps as nova-app-library reads them, since 12-07, and as the
// shell read them before it, on one tree made to hold each case: the same
// desktop entries left out, the same that ask for the discrete GPU, and the
// same file for each icon name. Before it: services/hidden-entries.sh (kept
// as lib/hidden-entries-old.sh), and AppLibrary.qml's find of every app and
// device icon and its choice among them, both as they were (below). The
// tree has the entries' cases (NoDisplay, Hidden, OnlyShowIn, NotShowIn,
// keys outside the entry's own section, CRLF lines, a NUL in a key, names
// in other languages, an ID in two folders, a folder below), Flatpak's
// exports (links to its own folders), links broken, to folders and out of
// the roots, a FIFO, the helpers pacman's database names, and the icons'
// (SVGs before PNGs, the biggest PNG, the first of two themes, app,
// device, category and legacy folders and no other, a theme that is a
// link). The new scan is asked for every name the old one found a file for
// (the real /usr/share/pixmaps among them, which both read), and for the
// names of none.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property string fx: home + "/fx"
  readonly property string plugins: Quickshell.env("TEST_PLUGINS")
  readonly property string scanner: plugins + "/../services/app-library"
  readonly property string oldEntries: Qt.resolvedUrl("lib/hidden-entries-old.sh").toString().replace(/^file:\/\//, "")
  readonly property var env: ({
    XDG_DATA_DIRS: [fx + "/flatpak/exports/share", fx + "/usr/local/share", fx + "/usr/share", fx + "/usr/share/", fx + "/linked-share"].join(":"),
    NOVA_PACMAN_DB: fx + "/db/local",
    NOVA_PACMAN_LOCAL: plugins + "/../../../../lib/nova/nova-pacman-local"
  })

  // The icon names the tree's entries give, none of them with a file, and
  // one of each case the tree has for icons.
  readonly property var names: ["nova-p-user", "nova-p-localized", "nova-p-svg", "nova-p-svg-later", "nova-p-two-svg",
    "nova-p-two-roots", "nova-p-png", "nova-p-breeze", "nova-p-tie", "nova-p-device", "nova-p-category", "nova-p-legacy",
    "nova-p-action", "nova-p-mime", "nova-p-noext", "nova-p-dir", "nova-p-broken", "nova-p-link", "nova-p-linkedtheme",
    "nova-p-elsewhere", "nova-p-linked", "nova-p-dot", "nova-p-case", "nova-p-missing", "org.app.Flat"]

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  Process {
    id: proc
    property var then: null
    property string input: ""
    environment: test.env
    stdinEnabled: true
    onStarted: if (input !== "") write(input)
    stdout: StdioCollector {}
    onExited: function(exitCode) {
      var then = proc.then
      proc.then = null
      then(exitCode, stdout.text)
    }
  }

  function run(command, input, then) {
    proc.command = command
    proc.input = input
    proc.then = then
    proc.running = true
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(make)

  function make() {
    run(["bash", "-c", tree, "bash", fx], "", function(code) {
      check(code === 0, "the tree is made")
      run(["bash", oldEntries, "Hyprland"], "", oldEntriesRead)
    })
  }

  // ------------------------------------------------------- the tree

  readonly property string tree: [
    'set -eu',
    'F=$1',
    'entry() { local file=$1; shift; mkdir -p "${file%/*}"; printf "[Desktop Entry]\\nType=Application\\nExec=true\\n" >"$file"; printf "%s\\n" "$@" >>"$file"; }',
    'icon() { mkdir -p "${1%/*}"; printf "<svg/>" >"$1"; }',
    'U=$HOME/.local/share/applications S=$F/usr/share/applications',
    // The user's entries.
    'entry "$U/user-shown.desktop" Name=Shown Icon=nova-p-user',
    'entry "$U/user-nodisplay.desktop" Name=No NoDisplay=true',
    'entry "$U/user-hidden.desktop" Name=Gone Hidden=true',
    'entry "$U/shadow.desktop" Name=Mine',
    'entry "$U/kde4/sub.desktop" Name=Sub NoDisplay=true',
    'printf "[Desktop Entry]\\r\\nName=Crlf\\r\\nNoDisplay=true\\r\\n" >"$U/crlf.desktop"',
    'entry "$U/localized.desktop" "Name=Game" "Name[de]=Spiel" "Name[ja]=ゲーム" "Comment[zh_CN]=游戏" "Name[ar]=لعبة" Icon=nova-p-localized PrefersNonDefaultGPU=true',
    'entry "$U/only-here.desktop" Name=Here "OnlyShowIn=GNOME;Hyprland;"',
    'entry "$U/only-elsewhere.desktop" Name=Elsewhere "OnlyShowIn=GNOME;KDE;"',
    'entry "$U/not-here.desktop" Name=NotHere "NotShowIn=Hyprland;"',
    'entry "$U/only-none.desktop" Name=None "OnlyShowIn=;"',
    'entry "$U/action-only.desktop" Name=Action "[Desktop Action big]" NoDisplay=true PrefersNonDefaultGPU=true',
    'printf "NoDisplay=true\\n[Desktop Entry]\\nName=Before\\n" >"$U/before-section.desktop"',
    'entry "$U/spaced.desktop" Name=Spaced "NoDisplay = true" "NoDisplay=True"',
    'entry "$U/again.desktop" Name=Again NoDisplay=true NoDisplay=false',
    'printf "[Desktop Entry]\\nName=Nul\\nNoDis\\0play=true\\n" >"$U/nul.desktop"',
    'entry "$U/a b.desktop" "Name=A B" NoDisplay=true',
    'entry "$U/no-end.desktop" Name=NoEnd; printf "NoDisplay=true" >>"$U/no-end.desktop"',
    'ln -s "$F/missing.desktop" "$U/broken.desktop"',
    'mkdir -p "$U/dir.desktop" "$F/a-folder"',
    'ln -s "$F/a-folder" "$U/linkdir.desktop"',
    'entry "$F/outside/out-hidden.desktop" Name=Out NoDisplay=true',
    'ln -s "$F/outside" "$U/outside"',
    'ln -s . "$U/loop"',
    'mkfifo "$U/fifo.desktop"',
    'entry "$F/link-target.desktop" Name=Linked NoDisplay=true',
    'ln -s "$F/link-target.desktop" "$U/linked-file.desktop"',
    // The system's, its share given twice, once with a / after it (which
    // finds no entry the first did not, and no icon folder again).
    'entry "$S/shadow.desktop" Name=Shadowed NoDisplay=true',
    'entry "$S/helper.desktop" Name=Helper',
    'entry "$S/helper-nodisplay.desktop" Name=HelperNo NoDisplay=true',
    'entry "$S/files.desktop" Name=Files',
    'entry "$S/gimp.desktop" Name=Gimp',
    'entry "$S/epoch.desktop" Name=Epoch',
    'entry "$S/game.desktop" Name=Game X-KDE-RunOnDiscreteGpu=true',
    'entry "$S/says-no.desktop" Name=No PrefersNonDefaultGPU=false',
    // A share's applications that is a link (not read, by find or the new
    // walk), and a share that is a link (read: its folders are folders).
    'entry "$F/apps-elsewhere/hidden-elsewhere.desktop" Name=Away NoDisplay=true',
    'mkdir -p "$F/usr/local/share"; ln -s "$F/apps-elsewhere" "$F/usr/local/share/applications"',
    'entry "$F/real-share/applications/linked.desktop" Name=LinkedShare NoDisplay=true Icon=nova-p-linked',
    'ln -s "$F/real-share" "$F/linked-share"',
    // Flatpak: the exports are links into the app's own folders.
    'A=$F/flatpak/app/org.app.Flat/current/active/export/share E=$F/flatpak/exports/share',
    'entry "$A/applications/org.app.Flat.desktop" Name=Flat Icon=org.app.Flat PrefersNonDefaultGPU=true',
    'entry "$A/applications/org.app.Hidden.desktop" Name=FlatHidden NoDisplay=true',
    'icon "$A/icons/hicolor/scalable/apps/org.app.Flat.svg"',
    'mkdir -p "$E/applications" "$E/icons/hicolor/scalable/apps"',
    'ln -s "$A/applications/org.app.Flat.desktop" "$A/applications/org.app.Hidden.desktop" "$E/applications/"',
    'ln -s "$A/applications/org.app.Gone.desktop" "$E/applications/org.app.Broken.desktop"',
    'ln -s "$A/icons/hicolor/scalable/apps/org.app.Flat.svg" "$E/icons/hicolor/scalable/apps/"',
    // pacman: nova needs nautilus; helperpkg and epochpkg came as another
    // app's dependencies; gimp was installed by name.
    'D=$F/db/local',
    'pkg() { local folder=$1 name=$2 reason=$3; shift 3; mkdir -p "$D/$folder"',
    '  { printf "%%NAME%%\\n%s\\n\\n%%VERSION%%\\n%s\\n\\n" "$name" "${folder#"$name"-}"; [[ -z $reason ]] || printf "%%REASON%%\\n1\\n\\n"; } >"$D/$folder/desc"',
    '  { printf "%%FILES%%\\n"; for f; do printf "%s\\n" "${f#/}"; done; echo; } >"$D/$folder/files"; }',
    'pkg helperpkg-2.1-3 helperpkg 1 "$S/" "$S/helper.desktop" "$S/helper-nodisplay.desktop"',
    'pkg epochpkg-1:2.0-1 epochpkg 1 "$S/epoch.desktop"',
    'pkg nautilus-49.0-1 nautilus 1 "$S/files.desktop"',
    'pkg gimp-3.0-1 gimp "" "$S/gimp.desktop"',
    'mkdir -p "$D/nova-1.0.0-1"; printf "%%NAME%%\\nnova\\n\\n%%VERSION%%\\n1.0.0-1\\n\\n%%DEPENDS%%\\nnautilus>=49\\ngum\\n\\n" >"$D/nova-1.0.0-1/desc"',
    // The icons: the home's, then each share's.
    'H=$HOME/.local/share/icons I=$F/usr/share/icons',
    'icon "$I/ThemeB/scalable/apps/nova-p-svg.svg"; icon "$H/hicolor/256x256/apps/nova-p-svg.png"',
    'icon "$H/hicolor/48x48/apps/nova-p-svg-later.png"; icon "$I/hicolor/scalable/apps/nova-p-svg-later.svg"',
    'icon "$I/ThemeA/scalable/apps/nova-p-two-svg.svg"; icon "$I/ThemeB/scalable/apps/nova-p-two-svg.svg"',
    'icon "$H/hicolor/scalable/apps/nova-p-two-roots.svg"; icon "$I/hicolor/scalable/apps/nova-p-two-roots.svg"',
    'for s in 16x16 128x128 22x22 48x48@2x 256x256 32x32; do icon "$I/hicolor/$s/apps/nova-p-png.png"; done',
    'for s in 32 64 48; do icon "$I/breeze/apps/$s/nova-p-breeze.png"; done',
    'icon "$I/ThemeA/48x48/apps/nova-p-tie.png"; icon "$I/ThemeB/48x48/apps/nova-p-tie.png"',
    'icon "$I/hicolor/scalable/devices/nova-p-device.svg"; icon "$I/hicolor/scalable/categories/nova-p-category.svg"',
    'icon "$I/AdwaitaLegacy/legacy/nova-p-legacy.png"',
    'icon "$I/hicolor/scalable/actions/nova-p-action.svg"; icon "$I/hicolor/scalable/mimetypes/nova-p-mime.svg"',
    'icon "$I/hicolor/scalable/apps/nova-p-noext.xpm"; icon "$I/hicolor/scalable/apps/.svg"',
    'mkdir -p "$I/hicolor/scalable/apps/nova-p-dir.svg"',
    'ln -s "$F/no-such.svg" "$I/hicolor/scalable/apps/nova-p-broken.svg"',
    'icon "$F/icon-elsewhere.svg"; ln -s "$F/icon-elsewhere.svg" "$I/hicolor/scalable/apps/nova-p-link.svg"',
    'icon "$F/theme-elsewhere/apps/nova-p-linkedtheme.svg"; ln -s "$F/theme-elsewhere" "$H/LinkedTheme"',
    'icon "$F/icons-elsewhere/apps/nova-p-elsewhere.svg"; ln -s "$F/icons-elsewhere" "$F/usr/local/share/icons"',
    'icon "$F/real-share/icons/hicolor/48x48/apps/nova-p-linked.png"',
    'icon "$HOME/.icons/default/apps/nova-p-dot.svg"',
    'icon "$I/hicolor/scalable/apps/Nova-P-Case.svg"'
  ].join("\n")

  // ------------------------------------------------------- the old scans

  property var oldLists: null
  property var oldIcons: null

  // AppLibrary.qml's idSet, as it was.
  function idSet(lines) {
    var ids = ({})
    for (var line of String(lines || "").split("\n")) {
      var id = line.trim().replace(/\.desktop$/, "")
      if (id) ids[id] = true
    }
    return ids
  }

  // Its lines as AppLibrary's SplitParser gave them.
  function lines(text) {
    var all = text.split("\n")
    if (all[all.length - 1] === "") all.pop()
    return all
  }

  function oldEntriesRead(code, text) {
    check(code === 0, "the old scan of the entries runs")
    // entrySearch's onSearched, as it was.
    var lists = { hidden: [], discrete: [] }
    for (var line of lines(text)) {
      var space = line.indexOf(" ")
      var list = lists[line.substring(0, space)]
      if (list) list.push(line.substring(space + 1))
    }
    oldLists = { hidden: idSet(lists.hidden.join("\n")), discrete: idSet(lists.discrete.join("\n")) }
    run(["bash", "-c", [
      'declare -A seen; icons=() roots=()',
      'IFS=: read -ra shares <<<"${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"',
      'for share in "${shares[@]}"; do icons+=("${share%/}/icons"); done',
      'for root in "$HOME/.icons" "$HOME/.local/share/icons" "${icons[@]}" /usr/share/pixmaps; do',
      '  [[ -d $root && -z ${seen[$root]:-} ]] || continue',
      '  seen[$root]=1; roots+=("$root")',
      'done',
      '((${#roots[@]})) || exit 0',
      'exec find "${roots[@]}" -path "/usr/share/pixmaps/*" -type d -prune -o \\( -path "*/apps/*" -o -path "*/devices/*" -o -path "*/categories/*" -o -path "*/legacy/*" -o -path "/usr/share/pixmaps/*" \\) \\( -name "*.svg" -o -name "*.png" \\) -print 2>/dev/null'
    ].join("\n")], "", oldIconsRead)
  }

  function oldIconsRead(code, text) {
    // iconSearch's onSearched, as it was.
    var files = ({})
    var size = function(file) {
      var match = /\/(\d+)(?:x\d+)?(?:@\d+x?)?\//.exec(file)
      return match ? Number(match[1]) : 0
    }
    for (var type of [".svg", ".png"]) {
      for (var line of lines(text)) {
        var file = line.trim()
        if (!file.endsWith(type)) continue
        var base = file.substring(file.lastIndexOf("/") + 1)
        var name = base.substring(0, base.length - type.length)
        if (!name) continue
        if (!(name in files) || (type === ".png" && files[name].endsWith(".png") && size(file) > size(files[name])))
          files[name] = file
      }
    }
    oldIcons = files
    var asked = Array.from(new Set(names.concat(Object.keys(files))))
    run([scanner, "Hyprland"], asked.map(name => name + "\0").join("") + "\0", (code, text) => compare(code, text, asked))
  }

  // ------------------------------------------------------- the new scan

  function sorted(set) {
    return Object.keys(set).sort().join(" ")
  }

  function compare(code, text, asked) {
    check(code === 0, "nova-app-library runs")
    var answer = null
    try {
      answer = JSON.parse(text)
    } catch (e) {}
    check(answer !== null, "it answers in JSON")
    if (!answer) return finish()
    var hidden = ({}), discrete = ({})
    for (var id of answer.hidden) hidden[id] = true
    for (var id2 of answer.discrete) discrete[id2] = true
    check(sorted(hidden) === sorted(oldLists.hidden), "the same entries are left out: " + sorted(hidden) + " | " + sorted(oldLists.hidden))
    check(sorted(discrete) === sorted(oldLists.discrete), "the same entries ask for the discrete GPU: " + sorted(discrete) + " | " + sorted(oldLists.discrete))
    check(answer.hidden.length === Object.keys(hidden).length, "an entry is left out once")
    var differ = asked.filter(name => (Object.prototype.hasOwnProperty.call(oldIcons, name) ? oldIcons[name] : undefined) !== answer.icons[name])
    check(differ.length === 0, "the same file for each of " + asked.length + " icon names"
      + differ.map(name => "\n  " + name + ": " + oldIcons[name] + " | " + answer.icons[name]).join(""))
    check(Object.keys(answer.icons).every(name => asked.indexOf(name) >= 0), "only the names asked for")
    // The tree holds what it should: the cases are there to compare.
    check(["helper", "helper-nodisplay", "epoch", "user-nodisplay", "kde4-sub", "crlf", "org.app.Hidden", "linked", "a b", "nul",
      "only-elsewhere", "not-here", "only-none", "linked-file", "no-end"].every(id => hidden[id] === true)
      && ["shadow", "files", "gimp", "out-hidden", "hidden-elsewhere", "action-only", "before-section", "spaced"].every(id => hidden[id] !== true),
      "the tree's entries are each left out or not as they should be")
    check(sorted(discrete) === "game localized org.app.Flat", "the tree's entries for the discrete GPU are theirs")
    var icons = answer.icons
    check(icons["nova-p-png"].endsWith("/256x256/apps/nova-p-png.png") && icons["nova-p-breeze"].endsWith("/apps/64/nova-p-breeze.png")
      && icons["nova-p-svg"].endsWith(".svg") && icons["nova-p-svg-later"].endsWith(".svg")
      && icons["nova-p-two-roots"].startsWith(home + "/.local/share/icons/") && icons["org.app.Flat"].startsWith(fx + "/flatpak/exports/")
      && !("nova-p-action" in icons) && !("nova-p-linkedtheme" in icons) && !("nova-p-elsewhere" in icons) && !("nova-p-missing" in icons),
      "the tree's icons are each found or not as they should be")
    finish()
  }
}
