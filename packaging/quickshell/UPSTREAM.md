# Nova's Quickshell patches, offered to Quickshell

`updates-on-stale-request.patch` and `desktop-entry-watch.patch` ([below](#desktop-entry-watchpatch)), each for Andre to read, change and post himself, as a pull request of its own to Quickshell (<https://git.outfoxxed.me/quickshell/quickshell>). Nothing here has been posted.

## Before posting

- **Quickshell's rules (`CONTRIBUTING.md`):** the description must be written by the person who posts it, not by an AI, and the change must be posted by a person who understands it and answers for it; accounts that post without a person in the loop are banned. The patch and these notes were made with an AI agent, so what follows is the facts to write it from, not a text to paste. An AI summary may go in a spoiler, as they allow.
- **Their form (`HACKING.md`):** a commit message `scope: what`, as the history has for the folder (`window: ...` for `src/window`, `core/desktopentry: ...` for the desktop entries); `just fmt`; `just lint-changed`; and a line in `changelog/next.md`, each fix being one a user sees. Neither was run here: no clang-format or clang-tidy was at hand, so `desktop-entry-watch.patch` follows `.clang-format` by hand.
- **Against main:** the patches are made on the tag v0.3.2. Check each one's code on main is still as the patch has it, and build and run its test on main before opening it.
- **A bug report first** is the other way in: their issue templates, with the steps and the test.

# updates-on-stale-request.patch

## The bug

`ProxyWindowBase::setUpdatesEnabled(true)` asks for a frame with `QQuickWindow::update()`, which goes through `QWindow::requestUpdate()`. That returns at once while `QWindowPrivate::updateRequestPending` is set, and on Wayland the flag can stay set for good (Qt 6.12.1):

1. a window draws a frame while the compositor shows nothing of it (a layer under a fullscreen window or an opaque one), so its frame callback does not come;
2. while it waits, the window is asked for a frame (the threaded render loop asks every window when any animation starts): `updateRequestPending` is set, and `QWaylandWindow::requestUpdate()` returns, a callback being due;
3. 100 ms without the callback, and QtWayland counts the window as not exposed;
4. the callback comes when the window shows again, but `QWaylandWindow::doHandleFrameCallback()` delivers a pending request only to a window that was exposed before it; the expose event after it is dropped by the render loop, the window's updates being off.

Every `update()` of that window is then ignored, the one `setUpdatesEnabled(true)` makes included, until something else (a resize, an expose with updates on) draws it. A shell that keeps a still background's updates off and turns them on to draw a change shows the old picture after a fullscreen window closes.

## The change

`setUpdatesEnabled(true)` clears `updateRequestPending` before it calls `update()`. When a request is pending for real (a callback still due to an exposed window), the `update()` right after sets it again and QtWayland delivers it with the callback, as before; at most one frame is asked for twice. `QWindowPrivate` is private API, as `QQuickWindowPrivate` already used there is.

## Test

Nova's `tests/qml/draw-on-change-covered-test.qml` (it uses Nova's `DrawOnChange` gate, which turns `updatesEnabled` on and off; a test for Quickshell would set it by hand): a background layer with its updates off, an opaque top layer (`surfaceFormat.opaque: true`) shown over it, a change drawn under it, an animation started, the opaque layer hidden and the background shown again, then a change. Each step waits for the compositor's frames, counted on a small overlay window that draws itself at each one. Under a headless sway 1.12, Qt 6.12.1: on 0.3.2 the last change is never drawn (no `frameSwapped` in 2 s), every run; patched, it is drawn at once. The same under a nested Hyprland, with a fullscreen window in direct scanout in place of the opaque layer.

# desktop-entry-watch.patch

## The bug

`DesktopEntryMonitor` (`src/core/desktopentrymonitor.cpp`) decides when `DesktopEntryManager` reads every desktop entry again. On 0.3.2 it watches, for each entry directory of `DesktopEntryManager::desktopPaths()` that exists at startup, the directory, the directories directly in it, and every parent up to `/` (`addPathAndParents()`). Three things follow:

1. **A change in a parent is a rescan.** `~/.local/share/applications` is under the home directory, so every file an app saves in the home by a rename, and every save of GTK's `~/.local/share/recently-used.xbel`, has every entry read again. On Nova, a desktop session of seven hours had 253 rescans, nearly all for files that were not entries.
2. **An entry directory missing at startup is never watched**, nor its parents (`if (!QDir(path).exists()) continue;`). Flatpak's `/var/lib/flatpak/exports/share/applications` and `~/.local/share/flatpak/exports/share/applications` are created by the first Flatpak install, so the app it installs is listed only at a rescan for another change, or after a restart. Point 1 hides this most of the time.
3. **A directory created inside an entry directory later is not watched**, nor any two levels down, though the scan reads them all.

Watching the parents did one thing right, in part: an entry directory reached through a symlink that is swapped for one leading elsewhere (a NixOS profile switch, `/run/current-system`, or a dotfile manager's link) changes the directory holding the symlink, which was among the parents when the link was on the entry directory's own path. A link further down a chain (`~/.nix-profile` leads to `profiles/profile`, which leads to `profile-N-link`) was missed, and in either case the watch stayed on the directory the old link led to, as a watch follows the directory it was made on, wherever it goes, as it does a directory moved away and made again. The change keeps what was right, and does the rest.

## The change

At startup and after each change, `lookAtDirs()` looks at the directories in one pass, each kept with what it is (its device and inode, from `stat()`, which follows symlinks), and `watch()` watches them and nothing else:

- every entry directory that exists, with every directory below it (`QDirIterator::Subdirectories`), the directory holding it and, if it is reached through a symlink, the directory holding what it leads to (`canonicalFilePath()`), as the watcher does not report its own directory moved away (Qt asks inotify for no `IN_MOVE_SELF`);
- for each one that does not exist, its nearest existing parent;
- for each symlink on the way to either, the directory that holds it, then the same for the link's target (a relative one taken from where the link really is), link by link (16 at most), so that a chain is followed.

No other parent is watched: an entry directory's grandparent moved away and made again (`~/.local/share`, with `applications` made again in it) is not seen until something changes in a directory that is watched, as on 0.3.2 for any directory but the parents. Nor is the count of directories below an entry directory capped: one that is a link to `/` has every directory of the system watched, as the scan reads every one of them already.

A change in a watched entry directory is a rescan, as before, and so is one reported under another path that reaches the same directory. A change elsewhere is a rescan only if an entry directory was created or removed with it, or is now another directory (a symlink swapped, a directory moved away and made again), and otherwise only moves the watches: down the path of a missing directory as its directories are created, and to a path's new directory. A watch follows the directory it was made on, not its path, so a path that now reaches another directory is watched again. After the watches follow, the directories are looked at again and the watches follow again, up to eight times, until nothing changed in between, so that a directory created, removed or swapped between the look and the watch is not missed. A directory the watcher is refused (`addPaths()` returns it: no permission, the inotify limit) is asked for again only once it changes (its `metadataChangeTime()`) or is another directory, rather than at each change, each time with Qt's warning. The 100 ms debounce is kept, and the directories are looked at in it, not at each event.

## Test

Nova's `tests/qml/desktop-entries-watch-test.qml`, `tests/qml/desktop-entries-new-folder-test.qml` and `tests/qml/desktop-entries-symlink-test.qml`, offscreen, each with an empty home of its own, counting `DesktopEntries.applicationsChanged` (one for each scan). Each waits for a new entry written after the changes, as the scans come one at a time, so a scan for a change comes before the one that finds the entry.

- With `~/.local/share/applications` there at startup, a file renamed into the home, `~/.local` and `~/.local/share`, three times each: on 0.3.2, rescans; patched, none. An entry in a directory made inside it, then one in a directory made in that: on 0.3.2 the second is never read; patched, both are. The directory moved away and made again with an entry in it, then a file renamed into `~/.local/share` three times and another entry there: on 0.3.2 the second is never read (or read at a rescan for something else); patched, the first rescan after each finds it, and the renames are none.
- With no `~/.local` at startup, a file renamed into the home three times, then `~/.local/share/applications` made with an entry in it, then another entry there: on 0.3.2 the directory is never read; patched, the first scan after the changes finds the entry, and the second entry is read.
- With `~/.local/share/applications` a symlink to `~/links/current`, a symlink to a directory in the home: a file renamed into the home and `~/.local/share`, three times each, is no rescan. `~/links/current` swapped for a link to another directory (`ln -s`, `mv -T`), then the first link swapped straight to a third: patched, the first rescan after each swap finds the new directory's entries, and the first after an entry written there later finds it; on 0.3.2 the renames are rescans, the first swap is not seen, and an entry written behind the second is not read. Then the directory it leads to moved away and made again, with an entry, and another entry written there after a file renamed into the home three times: patched, the first rescan after each finds it, and the renames are none. A directory in it with no permission (`chmod 000`), then let in, with an entry written there: one warning (the test fails on a second), and an entry written there later is read.
- A directory created between the look and the watch is left to the look after the watch: no test makes that moment come on demand.
- Ten minutes of a session's file activity, sealed (a home of its own on a tmpfs `/home`, Flatpak's directories in `XDG_DATA_DIRS` as a Flatpak setup has them): three saves of a file in the home, two of `recently-used.xbel`, files in folders below the home, an entry rewritten as it was, and a first Flatpak install at 8:40. On 0.3.2: 6 rescans (each save in the home or in `~/.local/share`, and the entry), and the Flatpak app never listed. Patched: 2 (the entry, and the Flatpak install), and the app listed 0.1 s after its install.
