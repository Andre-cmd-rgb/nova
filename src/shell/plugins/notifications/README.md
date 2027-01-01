# Notifications

The notification server of Nova's session, its toasts, the list of those that
went by, and Do Not Disturb.

| File | What it is |
|---|---|
| `Service.qml` | the server, the rows, the toasts' clocks, and what a click or a button does |
| `Notes.js` | the rules: the markup drawn, the commands taken, how long a toast stays, piles, what is kept |
| `ToastWindow.qml`, `Pile.qml`, `ToastCard.qml` | a screen's toasts, an app's pile, a toast |
| `History.qml` | the list |
| `Note.qml` | what a notification says, on a toast and in the list |
| `Dnd.qml` | the switch, and its hours |
| `Quiet.qml` | why toasts are held back now |
| `Bell.qml` | the bar's widget |

## Where a notification is

A notification comes up as a toast. A toast that leaves, by itself or
dismissed, goes to the list, and stays open to its app: its buttons work there
too. It is gone once it is answered, cleared from the list, or closed by its
app. One that is only passing (marked transient, or Nova's own answer to what
was just done) goes with its toast. The list keeps fifty, in
`$XDG_RUNTIME_DIR/nova/notifications/rows.json`: for a shell that restarts,
not past the session. What opens something from the list closes it.

A toast stays 8 s (5 s for a low one), longer if its app asks, up to 30 s. A
critical one, and one whose app asks so, stays until it is closed. No clock
runs while the pointer is on a toast, a reply is being written or the screen is
locked. An app's toasts are one pile; Nova's own, critical ones and those no
app is named on stand alone. Five piles are up at most, critical ones first.

A reply is written in the toast or the list. While it is, nothing else that
comes takes its place, and the pointer meets no window below, which would take
the keyboard. A click beside it, Escape, or the list opening ends it; what was
written is there when Reply is pressed again, as long as the notification is.

| | |
|---|---|
| click | its default action, else its app comes forward |
| right click, middle click, a swipe, the cross | dismiss |
| `SUPER + ,` | dismiss the newest; with `SHIFT`, all; with `ALT`, a click on it |
| `SUPER + SHIFT + ALT + ,` or the bell | the list |

`nova-shell notifications` has `toggleDnd`, `showHistory` and `dismissAll`.

## What holds toasts back

The lock; Do Not Disturb, by hand or at its hours (`nova notification
schedule`); an app that records the screen; and a game, a film or a
presentation in full screen. Nova's own answers and a script's critical ones
(`notify-send -u critical`) still come. But for the lock, what is up as it
begins goes to the list. What was held back, or was up and waited for an
answer, is told when it ends. The last two are by themselves, unless `nova
notification schedule automatic off`.

## What a notification may do

Any program on the session bus may send one, a sandboxed app's too.

- Its body is drawn anew from four tags (bold, italic, underlined, a link to
  the web or a mail); Qt never sees the sender's own markup, whose pictures it
  would fetch.
- A picture it names is shown from a copy (`Commons/Pictures.qml`).
- No hint carries a command. `nova-notification-send` leaves it in a file in
  Nova's runtime folder, which no sandbox sees, under a random name; the
  `nova-command` hint names it, the shell reads it as the notification comes,
  and the sender removes it. A notification with such a file is Nova's own.
  One that another program sends in its place loses the command.

## The name on the bus

Only Nova's shell serves `org.freedesktop.Notifications`, and only in Nova's
session. Another desktop's package may have the bus start its own server for
an app that notifies early; `nova-notification-name.service`
(`data/notifications`) keeps the name for the shell, for this session alone.
