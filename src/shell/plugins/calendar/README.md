# Calendar

Events and tasks: on this computer, in iCloud, Google or any CalDAV account,
kept in step both ways, and from read-only subscriptions. A window with a day,
a week or a month of them, reminders as notifications, and the days and the
agenda under the bar's clock.

Open it from the menu, the clock, a reminder, or with
`nova calendar [day|week|month] [day]`, the day being `2026-10-29` or what
`date` reads as one (`tomorrow`, `next friday`).

- **Everything moves by dragging:** an event to another day or time, its
  bottom edge to end it later, a task onto a day, into the hours or back into
  the list. A drag over empty hours, or over days, makes an event as long.
- **Everything works by keyboard:** ← → step, T is today, D W M the day, the
  week and the month, N a new event, / the search; Tab goes from item to item,
  Return opens one, Space ticks a task, Delete deletes.
- **A repeating event** asks: this time, or every time. One whose rule another
  program set moves one time at a time. A repeating task ticked off comes
  back at its next time.
- **The panes** at the sides come over the days in a narrow window.

## Accounts

- **iCloud** takes the Apple ID and an app-specific password, which Apple
  makes at account.apple.com. Its Reminders are not on CalDAV.
- **Google** signs in in the browser, with a client this copy of Nova has
  (below). It has events only, no tasks.
- **CalDAV** takes a server's address, a user name and a password.
- **A subscription** is an iCal link (`webcal://` or `https://`).

Passwords, tokens and subscriptions' links are in the login keyring, through
`secret-tool`, and nowhere else. `~/.config/nova/calendars.json` lists the
accounts and the calendars.

`src/calendar/google.json` is empty: Google lets a program use CalDAV only
with an OAuth client of its own, made by whoever builds Nova. In the Google
Cloud console: enable the CalDAV API, set up the consent screen with the scope
`https://www.googleapis.com/auth/calendar`, publish it, make a client of the
type Desktop app and put its `client_id` and `client_secret` in that file (for
a desktop app Google does not count the latter as a secret). A person can use
one of their own, in `~/.config/nova/calendar-google.json`.

## Sync

`nova-calendar-sync` (`src/calendar`) runs at login, every five minutes
(fifteen on battery), as the network comes back or the window opens, and a
moment after an edit; never behind the lock. An edit made offline waits in the
file, and the list says how many do.

Nothing is lost: an item changed on both sides is merged property by property,
and where both changed the same one, this computer's version stays beside the
server's as a copy. A change wins over a deletion. What was not sent to a
calendar that has become read-only goes to this computer's. A file that is gone, empty
or has lost most of its events at once is taken to be broken, and gets them
back. One the shell cannot read takes no edits.

## The files

Each calendar is an iCalendar file in `~/.local/share/nova/calendar/`, this
computer's `calendar.ics`, written whole after each change and read again when
another program changes it. What the calendar does not know in it is kept as it
was. `~/.local/state/nova/calendar-sync/` has what the servers last had.

Times are read in the zone their file defines or names, and floating ones on this
computer's clock. An event kept in another zone says its time there.

`Ical.js` is the file format, `Model.js` the items, their repeats, layout,
search and edits, `Store.qml` one file, `Calendars.qml` all of them and the
sync, `Service.qml` the reminders, `Panel.qml` the window.
