// quickshell: desktop-entry-watch.patch
// warns once: inotify_add_watch
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"

// Quickshell's watch on a folder of desktop entries reached through
// symlinks, each swapped for one that leads elsewhere, as a NixOS profile
// switch or a dotfile manager does, and on a folder in it that it may not
// watch. Nova's Quickshell watches the folders of entries, the folder
// holding each and what each leads to, and no other parent of theirs
// (packaging/quickshell/desktop-entry-watch.patch): a swap changes the folder
// holding the symlink, not the folder it led to, so that folder is watched
// too, for each link of a chain, and the folders are read again when they
// are other folders, as when the folder a link leads to is moved away and
// made again. A folder the watcher is refused (no permission) is
// asked for again only once it changes, not at each change, each a warning.
// Here ~/.local/share/applications is a symlink to ~/links/current, a
// symlink to a folder in the home, as ~/.nix-profile leads to
// profiles/profile and on. Checked:
//
//   - the entries at the end of the chain are read;
//   - a file renamed into the home and ~/.local/share is no reading of the
//     entries (Quickshell 0.3.2 watched every parent up to /);
//   - the far link swapped to another folder: the first reading after it
//     finds that folder's entries, and the first's are gone;
//   - an entry written later in that folder is read at the first reading
//     after it: it is watched;
//   - the near link swapped straight to a third folder: the same;
//   - that folder moved away and made again: the first reading after it
//     finds its entries; an entry written later in it is read at the first
//     reading after it, and a file renamed beside it in the home is none;
//   - a folder in it that may not be read, then may: an entry written in it
//     later is read, and the watcher, refused the folder, warns once.
//
// A new entry written after the changes is how the test knows Quickshell
// has seen them all: it reads one scan at a time, each after the last, so a
// reading for a change comes before the one that finds the entry.
ShellRoot {
  id: test

  readonly property string apps: Quickshell.env("HOME") + "/.local/share/applications"
  property int scans: 0
  property string awaited: ""
  property int scansBefore: -1

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  Waiter {
    id: waiter
    seconds: 10
  }

  Process {
    id: write
    property var then: null
    onExited: if (then) then()
  }

  function shell(script, then) {
    write.then = then
    write.command = ["bash", "-c", script, "bash", apps]
    write.running = true
  }

  function entry(name, file) {
    return 'printf "[Desktop Entry]\\nType=Application\\nName=' + name + '\\nExec=true\\n" >"' + file + '"'
  }

  function has(id) {
    return DesktopEntries.byId(id) !== null
  }

  // Each reading of the entries; the first that finds <awaited> notes how
  // many came before it.
  function scanned() {
    scans++
    if (awaited && scansBefore < 0 && has(awaited)) scansBefore = scans - 1
  }

  // After <script>, the first reading of the entries finds <id>, and
  // <also> holds: there was one for the change, and none before it.
  function firstReadingFinds(script, id, what, also, then) {
    awaited = id
    scansBefore = -1
    scans = 0
    shell(script, () => waiter.when(() => scansBefore >= 0, what, () => {
      check(scansBefore === 0 && also(), what + " (" + scansBefore + " readings before)")
      then()
    }))
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(begin)

  function begin() {
    shell('mkdir -p "$HOME/first" "$HOME/second" "$HOME/third" "$HOME/links" "$HOME/.local/share" && '
      + entry("First", '$HOME/first/nova-first.desktop') + ' && ' + entry("Second", '$HOME/second/nova-second.desktop')
      + ' && ' + entry("Third", '$HOME/third/nova-third.desktop')
      + ' && ln -s "$HOME/first" "$HOME/links/current" && ln -s "$HOME/links/current" "$1"', start)
  }

  // DesktopEntries is first asked for here, with the symlinks there.
  function start() {
    DesktopEntries.applicationsChanged.connect(scanned)
    waiter.when(() => has("nova-first"), "the entries at the end of the chain are read", () => {
      check(true, "the entries at the end of the chain are read")
      outside()
    })
  }

  function outside() {
    firstReadingFinds('for dir in "$HOME" "$HOME/.local/share"; do\n'
      + '  for i in 1 2 3; do printf x >"$dir/state.new" && mv "$dir/state.new" "$dir/state"; sleep 0.2; done\n'
      + 'done\n'
      + entry("Marker", '$1/nova-marker.desktop'), "nova-marker",
      "a file renamed into the home and ~/.local/share is no reading of the entries", () => true, farLink)
  }

  function farLink() {
    firstReadingFinds('ln -s "$HOME/second" "$HOME/links/current.new" && mv -T "$HOME/links/current.new" "$HOME/links/current"',
      "nova-second", "the far link swapped: the first reading after it finds the new folder's entries",
      () => !has("nova-first"), () => {
        firstReadingFinds(entry("Later", '$1/nova-later.desktop'), "nova-later",
          "an entry written later behind the far link swapped is read", () => true, nearLink)
      })
  }

  function nearLink() {
    firstReadingFinds('ln -s "$HOME/third" "$1.new" && mv -T "$1.new" "$1"', "nova-third",
      "the near link swapped: the first reading after it finds the new folder's entries",
      () => !has("nova-second"), () => {
        firstReadingFinds(entry("Last", '$1/nova-last.desktop'), "nova-last",
          "an entry written later behind the near link swapped is read", () => true, targetMoved)
      })
  }

  function targetMoved() {
    firstReadingFinds('mv "$HOME/third" "$HOME/third.old" && mkdir "$HOME/third" && ' + entry("Again", '$HOME/third/nova-again.desktop'),
      "nova-again", "the folder the link leads to moved away and made again: the first reading after it finds its entries",
      () => !has("nova-third"), () => {
        firstReadingFinds('for i in 1 2 3; do printf x >"$HOME/state.new" && mv "$HOME/state.new" "$HOME/state"; sleep 0.2; done\n'
          + entry("Behind", '$1/nova-behind.desktop'), "nova-behind",
          "an entry written later in it is read, and a file renamed beside it is no reading", () => true, refused)
      })
  }

  function refused() {
    awaited = ""
    shell('mkdir "$1/locked" && chmod 000 "$1/locked" && ' + entry("Other", '$1/nova-other.desktop'), () => {
      waiter.when(() => has("nova-other"), "an entry written beside a folder that may not be read is read", () => {
        check(true, "an entry written beside a folder that may not be read is read")
        shell('chmod 755 "$1/locked" && ' + entry("Let", '$1/locked/nova-let.desktop'), () => {
          waiter.when(() => has("locked-nova-let"), "the folder let in: an entry in it is read", () => {
            check(true, "the folder let in: an entry in it is read")
            shell(entry("Then", '$1/locked/nova-then.desktop'), () => {
              waiter.when(() => has("locked-nova-then"), "an entry written later in the folder let in is read: it is watched", () => {
                check(true, "an entry written later in the folder let in is read: it is watched")
                finish()
              })
            })
          })
        })
      })
    })
  }
}
