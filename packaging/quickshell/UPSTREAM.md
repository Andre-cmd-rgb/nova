# Nova's Quickshell patches, offered to Quickshell

`updates-on-stale-request.patch`, `desktop-entry-watch.patch` ([below](#desktop-entry-watchpatch)) and `pixel-data-sizes.patch` ([below](#pixel-data-sizespatch)), each for Andre to read, change and post himself, as a pull request of its own to Quickshell (<https://git.outfoxxed.me/quickshell/quickshell>). And one bug with no patch, as Nova does not need one, for a bug report: [the log file loses its last lines at exit](#the-log-file-loses-its-last-lines-at-exit). Nothing here has been posted.

## Before posting

- **Quickshell's rules (`CONTRIBUTING.md`):** the description must be written by the person who posts it, not by an AI, and the change must be posted by a person who understands it and answers for it; accounts that post without a person in the loop are banned. The patch and these notes were made with an AI agent, so what follows is the facts to write it from, not a text to paste. An AI summary may go in a spoiler, as they allow.
- **Their form (`HACKING.md`):** a commit message `scope: what`, as the history has for the folder (`window: ...` for `src/window`, `core/desktopentry: ...` for the desktop entries; `pixel-data-sizes.patch` touches the tray, `src/services/status_notifier`, and the notifications, a commit each, scoped as HACKING.md's example `service/mpris` is); `just fmt`; `just lint-changed`; and a line in `changelog/next.md`, each fix being one a user sees. Neither was run here: no clang-format or clang-tidy was at hand, so `desktop-entry-watch.patch` and `pixel-data-sizes.patch` follow `.clang-format` by hand.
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

# pixel-data-sizes.patch

## The bug

A tray icon's `IconPixmap` (also `OverlayIconPixmap`, `AttentionIconPixmap` and the tooltip's) and a notification's `image-data` hint (also `image_data` and `icon_data`) are raw pixels sent with their size, and 0.3.2 takes the size as the app says, never checking it against the bytes sent:

1. `DBusSniIconPixmap::createImage()` (`src/services/status_notifier/dbus_item_types.cpp`) wraps the bytes in a `QImage` of the width and height given, and `StatusNotifierItem::createPixmap()` scales it. A picture said to be larger than its bytes is read past their end: a tray icon of 65535x65535 in 4 bytes crashes in `QImage::scaled()`, and again at every start for as long as the app keeps the icon registered. `createPixmap()` picks the pixmap closest to the size asked for, a larger one over a smaller, so a short picture beside a good one may be the one read (a good 8x8 and a 4096x4096 in 16 bytes, for a 16-pixel icon). The list is read whole however long, with a copy of each picture's bytes, and the little-endian copy in `createImage()` takes 4 bytes for each byte of the picture, not for each pixel.
2. `DBusNotificationImage::createImage()` (`src/services/notifications/dbusimage.cpp`) does the same, and reads every row at `QImage`'s own row length, the row's bytes rounded up to 4, not at the sender's rowstride. `operator>>` warns of a bits-per-sample other than 8, a channel count `has_alpha` does not match, or a rowstride other than width x channels, but keeps the picture all the same. A picture of 4000x4000 in 16 bytes crashes; one of 65535x65535 crashes or hangs. A rowstride that is not the row rounded up to 4 is read at the wrong place: 3 channels with no padding (3x2 at a rowstride of 9) has its second row read 3 bytes late, and its end read past; 4 channels with 4 bytes past each row (4x2 at 20) has its second row read 4 bytes early. A GdkPixbuf's rows of 3 channels, padded to 4 bytes, are read right, its last row too, which libnotify sends without its padding (`(height - 1) * rowstride + width * channels` bytes).
3. `operator>>` reads the hint as `(iiibiiay)` whatever its D-Bus type: another, as `<(int32 4,)>`, `<[int32 4, 4]>` or `<@a{sv} {}>`, aborts Quickshell in `QDBusArgument`, and one close to it, as `(uuubuuay)` or `(iiibiiayi)`, is read as a picture all the same.

Any app on the session bus can send any of these.

And what a good picture costs: a notification's is kept with every byte sent, and `NotificationImage::requestImage()` gives each `Image` showing it the picture whole, whatever `requestedSize` it asks for (Qt does not scale what a provider gives). With this patch's cap of 4096 a side, that is 64 MiB of bytes and 64 MiB more for each size an `Image` asks for, for as long as the notification stays, which a critical one does until it is closed: ten of 2048x2048, each shown and drawn at 40x40, added 396 MiB to the shell. A tray icon's list keeps every pixmap it holds with all the bytes sent, which nothing bounds but the bus's message size.

A tray menu item's `icon-data` is a PNG that `DBusMenuPngImage::requestImage()` (`src/dbus/dbusmenu/dbusmenu.cpp`) decodes whole, whatever `requestedSize` it is asked for: one of 8192x8192, 1.3 MB sent, is 256 MiB decoded, on the thread that asked, the main thread for an `Image` that does not load asynchronously.

## The change

- `DBusSniIconPixmap::isValid()`: a width and height from 1 to 1024 and at least width x height x 4 bytes. `operator>>` for the list reads its first 64 pixmaps and keeps the first 16 good ones, in 4 MiB at most (a pixmap that would take those kept past it is left out, and a smaller one after it may still be kept), leaving the rest of the list unread, so the icon is drawn from its name or a pixmap kept, or as an icon with none, as when an app sends no pixmap. It warns of a list with pictures dropped or unread once, saying how many, and at most once in 10 seconds, saying how many lists it did not warn of: one warning per picture, from an app that sends 200,000 empty ones at each `NewIcon`, wrote 98 MB of log in 14 seconds and kept the shell's main thread busy. `createImage()` returns a null image for a pixmap that is not good, should one come another way, and its little-endian copy is a pixel's 4 bytes each.
- `DBusNotificationImage` keeps the rowstride. `operator>>` reads only a hint of the type `(iiibiiay)`, warning of another, and clears the bytes, with a warning, for a bits-per-sample other than 8, a channel count `has_alpha` does not match, a side of 0, under it or over 4096, a rowstride under width x channels, or fewer bytes than `(height - 1) * rowstride + width * channels`. `Notification::updateProperties()` gives such a notification no image (or the `image-path` hint's, if it has one) rather than the provider's URL. `createImage()` copies a good picture row by row at the sender's rowstride into a `QImage` of its own, so the last row may lack its padding, and the picture no longer points into the notification's bytes. `operator<<` sends the rowstride kept.
- `NotificationImage` holds the picture under a lock: `updateProperties()` reads the hint into a picture of its own and swaps it in, and `requestImage()`, which Qt calls on its image thread for an `Image` that loads `asynchronous`ly, copies it under the lock and draws from the copy. Without it, a notification replaced while its picture loads, by a taller one, was copied past its end: `createImage()` read the height and rowstride anew at each row while `updateProperties()` wrote the new ones (3 crashes in 3 runs of 30 replacements; 0.3.2 survives them, as it reads no rows).
- `NotificationImage` keeps the `QImage` alone: `setImage()` makes it from the hint (`createImage()`, row by row at the rowstride), scales it down to 256 pixels a side if it is larger, its shape kept (`Qt::SmoothTransformation`), and lets the bytes go, so a picture is 256 KiB at most. `requestImage()` gives it no larger than `requestedSize`, a side of 0 being any, its shape kept. The same ten pictures add under 32 MiB (some 3 MiB), most of it their way through the bus (pictures that are dropped add 16 MiB).
- `DBusMenuPngImage::requestImage()` reads the PNG's size from its header first (`QImageReader::size()`): one over 1024 pixels a side is not decoded, with a warning, and the menu item has no icon; another is decoded no larger than `requestedSize` (`QImageReader::setScaledSize()`), a side of 0 being any, its shape kept, a side never under a pixel. Qt decodes a PNG whole before it scales it, so the cap on its sides is what bounds the work: 4 MiB at most.

1024 a side for a tray icon and 4096 for a notification's picture are caps of this patch's choosing, as large as either is sent in earnest: 4 MiB and 64 MiB at 4 bytes a pixel, and a tray icon's list at most 4 MiB kept, one picture at the cap, for each of its four lists (`IconPixmap`, `OverlayIconPixmap`, `AttentionIconPixmap` and the tooltip's): 16 MiB an icon, where 16 pictures at the cap kept 64 MiB a list, and a pixmap of a pixel sent with any bytes after it more. The tray's cap also keeps `isValid()`'s width x height x 4 from overflowing, as it checks the sides first. 256 a side for a notification's picture kept is Nova's: it draws one 40 pixels a side, at a display scale of 3 at most, with room for twice the text size; a shell that draws them larger would want more, or the scaling left to `requestImage()` alone.

Left as it is, a bug of its own for a separate report: Quickshell's map of image handles (`liveImages` in `src/core/imageprovider.cpp`), which every tray icon and notification picture is in, has no lock. The main thread adds and removes a handle as a tray item or notification comes and goes, while `QsImageProvider::requestImage()` looks one up on Qt's image thread, for an `Image` that loads asynchronously, and calls it, as the main thread may be destroying it (a notification closed while its picture loads). The lock this patch adds covers only a `NotificationImage`'s own picture. Nova's shell keeps clear of it: an `Image` of Nova's loads in the background only a file, a web address or a `data:` URL (`Util.loadsAsync`, which `tools/lint-patterns` asks of each), so Quickshell's pictures load on the main thread. A mutex on `liveImages`, held by `QsImageProvider::requestImage()` through the handle's own `requestImage()` and by the handle's destructor, would close it for any shell; as the destructor of a derived handle runs before `~QsImageHandle()` takes it out of the map, the handle would have to leave the map at the start of its derived class's destructor, or the derived class's members be kept alive, which is why it is a report of its own.

## Test

Nova's `tests/qml/pixel-data-test.qml`, offscreen, on a session bus of its own (`dbus-run-session`, `// bus: session` in `tests/qml/run`), with a stand-in app (`tests/qml/stubs/dbus-app`, D-Bus in Python's standard library) and `gdbus call` for the notifications. On 0.3.2 the first tray icon loaded crashes it: a good 8x8 pixmap in blue beside a 1024x1024 in 16 bytes. Patched:

- that icon is drawn in blue; one whose only pixmap is 65535x65535 in 4 bytes draws the missing-icon picture; one with a name and that pixmap shows the name;
- one with a 1x1 pixmap in red, 63 of no size and a 16x16 in green after them, and one with 16 of 2x2 in red and the green one after them, are drawn in red (0.3.2 draws both in green, and so does the patch without its cap of 64 read for the first, or of 16 kept for the second);
- one with the red 1x1 and a whole 1025x1 in green, and one with the red 1x1 and a 2147483647x2147483647 in 4 bytes, are drawn in red: without the cap of 1024 a side, the first is drawn in green, and the second aborts Quickshell, as width x height x 4 overflows to a negative count, which 4 bytes pass, and `createImage()` asks for that many pixels;
- one with a whole 1024x1024 in red and a 16x16 in green after it, and one with a 16x16 in green sent with 5 MiB and the red 1x1 after it, are drawn in red: the green is past the list's 4 MiB (without that cap, both are drawn in green);
- the dropped pictures of ten icons, one of them with 200 pixmaps of no size, are one warning (the test fails on a second);
- notifications whose `image-data` is 4000x4000 in 16 bytes, 65535x65535 in 4, 4097x1 in 16388, 4x4 with a rowstride of 8, `has_alpha` with 3 channels, 16 bits a sample (4x4 at a rowstride of 32, in 128 bytes), or of the types `(i)` and `ai` (`image-data`), `a{sv}` (`image_data`) and `(iii)` (`icon_data`) have no image, and Quickshell runs on;
- each row of a 4x2 picture of 4 channels at a rowstride of 20 (red, then yellow) and of a 3x2 picture of 3 at 9 (green, then blue, white, blue) is drawn in its colours at its first pixel (0.3.2 draws the second rows' black and white), and so is a 3x2 of 3 channels at 12, its last row unpadded (21 bytes: green, then cyan);
- a notification of 2048x2048, loaded asynchronously, replaced 30 times by one of 1x4096 and back as fast as the server answers: Quickshell runs on, and the 2048x2048 picture shows, kept at 256x256 (the patch before this lock crashed).

And `tests/qml/notifications-memory-test.qml`, the same way: a notification of 2048x1024 is 256x128 in an `Image` of no `sourceSize` and 40x20 in one of 40x40 (before the cap, 2048x1024 in both), and ten of 2048x2048, each in an `Image` of 40x40 drawn once, add under 32 MiB (some 3 MiB) to the shell's resident set, read page by page from `/proc/self/smaps_rollup` (before, 396 MiB).

And `tests/qml/tray-menu-icon-test.qml`, the same way, the stand-in app serving a tray item's menu (`com.canonical.dbusmenu`): of its entries' PNG icons, one of 8192x8192 and one of 512x256, each in an `Image` of 16x16 loaded on the main thread, the first has no picture, at once, and the second is 16x8 (before, 8192x8192 and 512x256).

Probes, sealed on a private bus: on 0.3.2, a segfault for a tray icon of 65535x65535 in 4 bytes and for notifications of 4000x4000 in 16 bytes and 65535x65535 in 4, and an abort for an `image-data` of the type `(i)`, `ai` or `a{sv}`; patched, for 28 pictures of sizes that do or do not hold, 14 hints of another type (and 6 in `image_data` and `icon_data`) and 12 tray icons' lists, the warnings and Quickshell running on, and each good picture loaded. The replacement race above, 3 runs: patched, Quickshell runs on, 31 pictures loaded in each. 200,000 tray pixmaps of no size with `NewIcon` twice a second for 14 seconds: one warning, a 2 KB log, the shell's timers on time, 84 MB of memory at most.

# The log file loses its last lines at exit

No patch: a bug report, with the facts below. Nova's shell does not need a fix, as `nova-launch-shell` sends Quickshell's output to the journal, which has every line, and Nova's tests read that output or wait for a line in the log while Quickshell runs (`tests/unit/cli/launch-shell.bats`).

## The bug

On 0.3.2, `LogManager::initThreadLogging()` (`src/core/logging.cpp`) moves the `ThreadLogging` that writes `log.qslog` onto a `QThread` of its own, and `ThreadLogging::initFs()` connects `LogManager::logMessage` to `ThreadLogging::onMessage` with `Qt::QueuedConnection`. Nothing stops that thread or waits for it as Quickshell exits: `launch()` (`src/launch/launch.cpp`) returns from `QGuiApplication::exec()`, deletes the application and returns. A message still queued for the thread then is never written, so `qs log` does not show the last lines a shell logged before it quit. The terminal output has them: `LogManager::messageHandler()` writes it at once, on the thread that logs.

## How often

A `shell.qml` whose `Timer` reads a `FileView` twenty times, then calls `console.debug(...)`, `console.warn("a warning")` and `Qt.quit()` at once, run offscreen with `quickshell -n --no-color --no-detailed-logs -p <dir>`, then read with `qs log --no-color <log.qslog>`. Quickshell 0.3.2 as released (Arch's 0.3.2-1 code, without Nova's patches, built against Qt 6.12.1), on a ThinkPad P1 Gen 4i:

- six shells at once, all on one CPU (`taskset -c 3`): 14 runs of 300 had no warning in the log, one of them neither the debug line nor the warning;
- four shells at once, on any CPU: 0 of 300.

The warning was in the terminal output every time. On GitHub's runners Nova's CI met it once (2026-12-04), in a test that read the log right after such a shell quit.

## A fix

Have the log thread finish before Quickshell exits: after `exec()` returns (or on `QCoreApplication::aboutToQuit`), `quit()` the thread and `wait()` for it, which runs the queued messages first; or write the last messages on the thread that logs once the event loop has ended.
