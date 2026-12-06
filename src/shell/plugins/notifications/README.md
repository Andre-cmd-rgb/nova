# Notifications

Nova's notification server (`org.freedesktop.Notifications`, Quickshell's
`NotificationServer`) and its toasts at the top right of every screen:
`Service.qml`. Five show at once, the newest, critical ones first, so that
newer toasts never push one that never runs out into the count; the others
wait below them as
a count ("3 more notifications"), each made and its picture loaded only once
it shows (`components/ToastWindow.qml`), fifty at most: an app may send any
number, critical ones too, which never run out, and the oldest waiting
beyond fifty go to the history as though run out. A toast's time counts
from its arrival, whether it shows or waits, and stops while the pointer is
on it (the service's clocks, one timer for all): counted only while it
showed, it started over each time a newer one pushed it below the five, and
a stream of toasts never ran out. A restart judges the toasts it brings back
by the same clock (`Notes.endsAt`). Do Not Disturb and its hours, the history (the last ten
toasts, replayed on Super+Shift+Alt+comma) and the toasts on screen across a
shell's restart are kept in `$XDG_STATE_HOME/nova/` (`files.sh`,
`components/ToastFiles.qml`), one job at a time: a toast that leaves the
screen before its file is written goes straight into the history, one run
of `files.sh` where a write and a move were two. The rules apart from the QML, what a toast may
show and how long it stays, are in `NotificationLogic.js`.

A picture a sender names as a file (its app icon, an image) is shown from
the toast's own copy in the state folder, once `files.sh` has made it, and
never read where the sender put it: the file may be a pipe, which would
stall every picture the shell loads and its quit. `files.sh` copies it with
`nova-picture-copy` (through `Commons/picture-copy.sh`'s `copy`), the shell's
one copy of a picture another program names: a regular file alone, looked at without opening it and opened
without waiting (a lease or a pipe stops nothing), read within 1 s and 5 MiB
at most, as a picture that names no other file (a PNG, JPEG, GIF, WebP, BMP,
TIFF or XPM as it is, when its header says it is 512 px a side at most,
twice a toast's room of 256; one past that drawn no larger than the room by
vips in Nova's sandbox, and one past 16384 by 16384 refused; an SVG, which
could name a pipe, drawn as a PNG by librsvg in the same sandbox within 1 s
more), the user's alone to read. The service's sweep as
the shell starts makes the folder and its copies the user's alone, and
removes a copy a Nova before kept unchecked. The toast keeps the picture's
room while its copy is made, and shows the app's icon in its place when the
copy is refused (`Service.refused`).
A picture held in memory is shown as it is, and an icon by its plain name
(`Pictures.icon()`: a name with a folder in it could climb out of the theme
to such a file); one on the network never.
A picture held in memory (`image://qsimage`, sent as data) loads on the main
thread, a file's copy in the background (`Util.loadsAsync`): Quickshell's map
of the pictures it holds has no lock, and one loaded on Qt's image thread
while its sender closed the notification could crash the shell.

What a sender says is cut on arrival (`NotificationLogic.js`, `MOST`): a body
at 4096 characters, a summary at 1024, the app's name at 256; an icon's or a
picture's name longer than a path is none. A toast's file is one argument to
`files.sh`, which the kernel takes up to 128 KiB. The file jobs run one at a
time, and one that cannot start at all is over all the same, so the jobs
after it run (`tests/qml/notifications-big-test.qml`).

## What a notification runs

A toast of Nova's own can run a command when it is clicked (Super+Alt+comma
clicks the newest), and can have up to three buttons, each with a command of
its own: a crashed app's Reopen, a printer's Open Printers. The shell runs
these as they are, never through a shell, and outside any sandbox, so they
must come from Nova and nowhere else.

A notification's hints cannot say that: any program on the session bus may
send them, a sandboxed app's too, since a Flatpak's calls arrive through its
bus proxy, which runs outside the sandbox. So no hint carries a command. A
sender writes the commands into a file of its own in Nova's runtime folder,
`$XDG_RUNTIME_DIR/nova/notifications/`, which only the user's own programs can
reach (0700; a Flatpak or a snap is not given it), under a name of 32 random
hex digits, and the notification's `nova-command` hint carries that name:

```json
{"argv": ["xdg-open", "/home/me/Downloads/a.pdf"],
 "buttons": [{"says": "Open", "argv": ["xdg-open", "/home/me/Downloads/a.pdf"], "main": true}]}
```

Both keys are optional; a file with neither still says that the notification
is Nova's own, which is what lets a toast sent as `nova-action` through Do Not
Disturb (one that only calls itself so is kept back like any app's). An argv
written in a hint (the old `nova-exec-argv` and `nova-buttons`) runs nothing
and shows no button, whoever sends it.

- **Sending.** `nova-notification-send` (`nova notification send`) is how a
  Nova program sends one: `--exec <program> [args...]` for a click,
  `--button <words>` to put that on a button, `--buttons <json>` for buttons
  with commands of their own. A notification with a command takes its text
  after `--`, and the command after the text (`… -- <headline> <description>
  --button <words> --exec …`): nothing before `--` can bring one, so a word
  from outside, a synced task's title say, is text whatever it says.
- **Claiming.** The first notification that names a file claims it
  (`components/Commands.qml`): the file becomes the toast's own,
  `<stem>.json`, its time and id, and no other notification gets anything
  from that name.
- **Belonging.** A command belongs to what the notification said when it
  brought it. Any program may send a notification under the id of one on
  screen (`replaces_id`), a sandboxed app's too; new words that bring no
  claim of their own, in place or as a new notification under the same file
  name, take the file away, so that a click on them runs nothing, live, from
  the history or after a restart. A Nova program updating its own toast
  sends a new file with it.
- **Keeping.** The toast's file stays while the toast is on screen or in the
  history, so that a toast back after a restart, or replayed, still runs it;
  it goes with the toast when that asked something (an offer) or was let go,
  and with the history's oldest when a newer one pushes it out. A sweep as the
  shell starts takes away the rest, and the folder itself ends with the
  session, so nothing runs from a toast of an earlier boot. The files in the
  state folder keep no command.

Where a name can be read: in the runtime folder, in the notification's hints,
and, for the length of the call, on `busctl`'s command line, which
`nova-notification-send` runs, where another of the user's processes can read
it in `/proc`. That is safe: a sandboxed app cannot (a Flatpak app has a PID
namespace of its own), a program that can runs as the user outside any
sandbox and could run the command itself, and a name is claimed within
milliseconds of the call, after which it names nothing. Nowhere else: hints
are not sent on to other clients, the server's `GetServerInformation` says
only its name and version, and the history keeps no name.

Tests: `tests/qml/notifications-test.qml` (the rules),
`tests/qml/notifications-picture-test.qml` (a picture from its copy, never
from a pipe), `tests/qml/notifications-flood-test.qml` (an app that floods
the toasts with pictures it closes at once, and with critical ones, of
which five show and fifty wait, a critical one shown among newer normal
ones, with low-urgency ones that run out waiting
too, and with a thousand, on a bus of the test's own),
`tests/qml/notifications-ten-thousand-test.qml` (ten thousand critical
ones, answered in bounded time, with one file job a notification at most,
and what the files of three hundred come to),
`tests/qml/notifications-commands-test.qml` (the service
against the installed `nova-notification-send`),
`tests/qml/notifications-keep-test.qml` (what the files keep across the
history and a restart, and whose a command is),
`tests/unit/cli/notification-send.bats` and
`tests/unit/tools/notification-commands.bats`.
