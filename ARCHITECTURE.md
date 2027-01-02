# How Nova is put together

Nova is a desktop you install on top of CachyOS with one command: Hyprland, a Quickshell shell, a theme engine and a Settings app. It is not a distribution. CachyOS owns the kernel, drivers, boot, memory, network setup and updates; Nova owns what you see and touch.

This is the contract. Every part follows it, and a change that cannot says why here first.

## The rules

1. **Nova never changes another desktop.** KDE, GNOME and plain Hyprland on the same computer behave exactly as before Nova came. So:
   - every systemd user unit hangs from `nova-session.target`, never from `graphical-session.target` or `default.target`;
   - the session's environment is `/usr/share/uwsm/env-nova`, which uwsm reads for Nova alone;
   - portals are chosen in `nova-portals.conf`; `XDG_CURRENT_DESKTOP` is `Nova:Hyprland`;
   - what a closed lid, the power button or idle time do is held by an inhibitor while a Nova session runs, never written into logind's settings;
   - no drop-in for another package's unit, no file in `/etc` that another package reads, no masked autostart. What Nova does not want running is not started by Nova's session. The one exception is in `/run/user`, for the length of a Nova session: `nova-sign-ins.service` adds an option to the apps built on Chromium that start with it, without which they would be signed out in KDE, and takes it back at the end.
2. **Nova changes no system setting.** No kernel parameters, sysctls, modprobe files, initramfs, boot loader, zram, pacman.conf beyond its own repository, or network settings. The one exception goes with Nova's own login screen: where that is on, `nova-boot-screen` sets plymouth's theme and the head of `/boot/limine.conf`, so that the computer starts with the maker's logo and Nova's name, and with no menu if there is one system in it. What is not as CachyOS makes it stays as it is, and `nova login off` and `nova remove` give back what was there.
3. **Everything comes off again.** `nova remove` leaves the computer as it was. Files below `/usr` and `/etc` are pacman's. A file of the user's that Nova has to change is changed through `nova-home` (below), which keeps the original. Nothing is written to a home before the first Nova login.
4. **Stock packages.** Nova runs on CachyOS's own Hyprland, Quickshell and Qt, unpatched. Where a patch used to help, find another way or do without.
5. **The user's files win.** Nova's defaults are in `/usr/share/nova`; what the user sets is in `~/.config/nova`, and Nova never rewrites a file a person is meant to edit.
6. **Quiet.** Nothing polls while nothing changes. No process that only waits if systemd, D-Bus or inotify can wait for it. Nothing animates when nobody looks. On battery the idle desktop wakes the processor as rarely as a still screen can.

## Names and places

| What | Where |
|---|---|
| Programs run by people | `/usr/bin/nova` only |
| Helpers, `nova-<group>-<verb>` | `/usr/lib/nova/bin`, on the session's `PATH`; `nova <group> <verb>` runs them |
| Programs only Nova runs | `/usr/lib/nova` |
| Defaults, themes, the shell | `/usr/share/nova` (`$NOVA_PATH`) |
| Hyprland's settings | `/usr/share/nova/default/hypr`, started from `hyprland.lua` there |
| The user's Hyprland settings | `~/.config/nova/hypr/{monitors,input,bindings,looknfeel,autostart}.lua`; `~/.config/hypr` is never read or written |
| The user's shell settings | `~/.config/nova/shell.json` |
| State | `~/.local/state/nova`; never `~/.cache`, which sandboxed apps can write |
| The session in the login screen | `/usr/share/wayland-sessions/nova.desktop` |
| For the whole computer | `/var/lib/nova` |

## Shared pieces

- **`nova-session.target`**: wanted by nothing; Hyprland's start hook starts it once the environment is handed on. It ends with the session.
- **`nova-home`** (owner: install): the only way to touch a user's own file outside `~/.config/nova` and `~/.local/state/nova`.
  `nova-home adopt <path>` keeps the original in `~/.local/state/nova/home/` (or that there was none) the first time, and does nothing after; `nova-home restore [<path>]` puts it back; `nova-home list` says what is kept; `nova-home put <path>` adopts a file and writes standard input to it; `nova-home wrote <path>` says that an adopted file was just changed by Nova. Prefer adding one include line to a file over replacing it.
- **Theme state**: `~/.local/state/nova/current/theme/`, written whole by `nova-theme` and then swapped in. Templates are `theme/templates/*.tpl`. An app's part (where its file goes, how it is told to reload) is a script in `theme/apps/<group>/<app>`, installed to `/usr/lib/nova/theme.d/<app>` and run by `nova-theme-apply` with the theme folder as its argument; it exits 0 and does nothing where its app is not installed, never starts the app, and takes under 100 ms or goes to the background.
- **Settings pages**: each is one `<Name>View.qml` in `src/shell/plugins/settings`, listed in `pages.json` with its id, label, icon, search words and the sections of `nova-settings state` it shows. The window never names a page in code. `search-index.json` is made when Nova is built, not committed.
- **Shell controls** come from `src/shell/Ui` and measures, colours and motion from `Commons/Style.qml` and `Commons/Color.qml`. No part draws its own button, switch, slider, menu or list row.

## The look

Nova's look is the one it has: dark, flat, thin bar, JetBrains Mono and Inter, round corners, one accent, drawn from the wallpaper when the theme is adaptive. What "perfect" means here:

- Everything lines up to the 4 px grid, at scales 1, 1.25, 1.5, 1.6 and 2. Icons are optically centered. Text is never cut off without an ellipsis, and never overlaps at 200% text size.
- One way to do each thing: the same row, the same switch, the same spacing everywhere. If two screens differ, one is wrong.
- Motion explains: things grow from where they were opened and leave faster than they came (about 200 ms in, 130 ms out). Nothing bounces, nothing blocks a key press, and everything honors reduced motion.
- No text that says all is well. Empty places say what to do, in a few words.
- Every control works by keyboard, shows its focus, and has a name for a screen reader.
- Windows tile. Super+T floats one. There are no title bars, no dock and no window buttons.

## The words

Every text a person reads sounds as if one person wrote it. `tests/unit/tools/words.py` checks what a program can:

- Sentence case, everywhere: "Lock screen", "Add printer…". Names keep their capitals: Nova, App Center, Do Not Disturb, Caffeine, Quick Look, Wi-Fi, Bluetooth.
- Short and plain, the thing to do first. A failure says what to do next: "The looks could not be read. Choose one in Settings later." No blame, no jargon, no "please", no "successfully".
- One name for one thing: Nova (never "Nova 2"; a version is "Nova 2.1.0"), the bar, a display (the screen is what it shows), sound, the wallpaper, an app, a folder, space on the disk, a user name, a password (also of a drive or a network). A display's scale is 125%. Lock, sleep, restart, shut down, log out; sign in is for accounts. Join a Wi-Fi network, connect a device.
- American spelling, no contractions, a straight ' and curly “quotes”.
- Keys are written Super+Shift+R, figures 10%, 8.4 W and 1.2 GB. A command is written as it is typed: `nova battery`.
- All of it is in English, the names of days and months too, in the order the region writes them (`ClockFormat.dayOf()`), and a time has the hours of the bar's clock (`ClockFormat.timeOf()`).

## Code

- Bash for glue, Rust for what runs long or parses what others write, QML for what is seen, Lua for Hyprland. No new language and no Rust dependency.
- A comment says why, in a line or two, only where the code cannot. No history of the change, no measurements, no dates.
- Shorter wins. Before adding, look for what can go: an option nobody changes, a fallback for a computer that is not CachyOS, a check for something that cannot happen.
- Every bug fixed gets a test that fails without the fix. Tests check what a person would notice, not how the code is written.
- Errors say what to do next.
- Commit messages: `area: what changes for the user`, in the present tense.

## Who owns what

`ci/areas/<area>` lists each area's files; every file has one owner. Only its owner changes it. A new file goes where the patterns already reach, or the owner adds a pattern of its own to its area's list. What another area has to change goes into the hand-over, with the exact change wanted.

## CI

Nothing is built or tested on a laptop. Push to `n2/<area>`; one job builds what changed and runs `ci/run area <area>`: ownership, lints, the area's Rust crates, unit and QML tests, and for anything seen on screen, pictures of every window (`gh run download`, artifact `shots`). `nova2` runs everything, in parts side by side. `ci/vm` installs Nova on a real CachyOS in a virtual machine, uses it, takes pictures, and removes it again.
