# Plugins

Apart from its core (`shell.qml` and `services/`), everything the shell
shows or runs is a plugin in this directory: the bar and its widgets, the
panels, overlays and menus, and the services that have no window. All of
them ship with Nova. This page is for writing one; how the shell is put
together is in [../README.md](../README.md).

## The manifest

A plugin says what it is in a `manifest.json` in its directory, or, for the
small bar widgets that share `bar/widgets/`, a `<Name>.manifest.json` beside
its QML. When Nova is built, [`tools/plugin-index`](../../../tools/plugin-index)
collects them into `index.json`, refusing a missing field, an unknown kind, an
entry point that is not there or an id used twice; the shell reads that one
file when it starts.

```json
{
  "id": "nova.weather",
  "name": "Weather",
  "kinds": ["service", "bar-widget"],
  "entryPoints": { "service": "Forecast.qml", "barWidget": "BarWidget.qml" },
  "barWidget": { "switchable": true }
}
```

| Field | What the shell does with it |
|---|---|
| `id` | names the plugin in `shell.json`, in the IPC and to other plugins |
| `name` | what `listPlugins` shows, and the error for a plugin that has no off |
| `kinds`, `entryPoints` | which parts it has, and the QML file of each (below) |
| `keepLoaded` | a panel, overlay or menu loaded at startup, and never unloaded; each is listed, with why, in `tests/unit/shell/idle-work.bats` |
| `enabledByDefault: false` | off until `shell.json` names it, in the bar or in `plugins` |
| `alwaysOn: true` | no off: the bar, the lock and the volume keys |
| `first: true` | a service made with the boot's lock, before the rest of the shell, which waits for the lock to be drawn (`Commons/BootLock.qml`): the lock, and what the session's apps reach over D-Bus as they start, once the lock is secure (the notifications, polkit's agent); listed in `tests/unit/tools/plugin-index.bats` |
| `barWidget.defaultSection` | where the widget goes when switched on, if Nova's default layout does not have it; else the center |
| `barWidget.switchable: true` | Settings → Menu Bar has a switch for the widget; any other widget is always on the bar |
| `barWidget.shownWith` | the id of the plugin whose service the widget shows, and only while that plugin is on (Screen Time's widget, `nova.screentime-today`, with `nova.screentime`); Settings → Menu Bar says so under the widget's switch while that plugin is off, and the build refuses an id that is no plugin with a service |

Settings lists a widget by
`barWidget.displayName` (else `name`) and `barWidget.description` (else
`description`), read by `nova-settings state`; a manifest sets those two
only where the widget is put otherwise than the plugin.

## Kinds and entry points

| Kind | Entry point | When it runs |
|---|---|---|
| `service` | `service` | one object while the plugin is on: made the moment it is switched on, destroyed when it is switched off |
| `panel`, `overlay`, `menu` | the same name | loaded the first time it is summoned (or at startup, with `keepLoaded`), and kept until it is hidden |
| `bar-widget` | `barWidget` | a component the bar puts in each slot of its layout that names the plugin |
| `bar` | `bar` | the bar, `nova.bar`, which the shell makes itself |

The three window kinds differ only in the window the plugin makes; the shell
loads them alike, from the entry point of the first of `panel`, `overlay` and
`menu` the plugin has. A plugin can have several kinds: the weather is a
service and a bar widget, the calendar a service and a panel. Where
the widget must go on and off apart from the service, it is a plugin of its
own in the same directory: Screen Time records (`nova.screentime`, a service)
without its widget on the bar (`nova.screentime-today`).

On and off: a plugin is on unless `shell.json` lists it in
`disabledPlugins`; one with `enabledByDefault: false` is on only while
`shell.json` names it, and one with `alwaysOn` whatever it says. Being in the
bar is apart from that: switching a widget off, in Settings or with
`setPluginEnabled`, takes it out of the bar, and while its plugin is on its
component stays made, ready to be put back. `shell.json` is the user's
`~/.config/nova/shell.json`, or Nova's `$NOVA_PATH/default/shell.json` while
there is none; the rest of its rules are in
[../README.md](../README.md#persisted-state).

## What the shell hands an entry point

The shell sets these on a service and on a panel, overlay or menu, each only
when the root object declares a property of that name, and only once the
object exists: they are not there yet in `Component.onCompleted`.

- `shell`: the shell, below.
- `manifest`: the plugin's manifest.
- `service`: for a panel, overlay or menu of a plugin that is a service too,
  that service (the calendar's panel, for one).

A bar widget gets its own from the bar instead (see `Ui/BarWidget.qml`):
`bar`, the bar it sits in; `widgetId`, its id; and `settings`, its entry in
the layout. It reaches the shell as `bar.shell`.

Each screen's bar has a copy of every widget, so a widget does no work of
its own: no `Process`, polling `Timer`, watched file or other watcher. The
work is its plugin's service's, once for all the copies. The widget names
the service in `sharedId`, reads it as `shared`, and holds it while the copy
lives (`Ui/ServiceHold.qml`, which a part of a widget, such as an indicator,
uses by itself). A service built on `Ui/BarWidgetService.qml` works while a copy holds
it (`wanted`) and rests while none does. It reads its settings from the
first copy's entry with `setting(name, fallback)`, and `panelOpen` tells
whether a copy's panel is open. A watch shared with the rest of the shell,
such as rfkill's, is a singleton in `Commons` instead.
[`tests/unit/shell/idle-work.bats`](../../tests/unit/shell/idle-work.bats)
fails on a widget's own process, file watch or poll, unless it is listed
there with its reason.

## What a plugin can ask of the shell

| Member | |
|---|---|
| `serviceFor(id)` | another plugin's service, or null while that one is off or not made yet; a binding on it follows |
| `summon(id, payload)` | opens a panel, overlay or menu, or a bar widget's panel; false when the plugin is unknown, off, has nothing to open, or is a widget not in the bar |
| `hide(id)` | closes it |
| `shellConfig`, `barConfig` | the config in effect, and its `bar` part: read them, never change them; each is a new object when it changes |
| `updateEntryInline(id, settings)` | writes the plugin's own settings, all of them, into its entries in the bar layout, else into its entry in `plugins`; saves, and answers true, only when an entry changes |
| `mutateShellConfig(change)` | calls `change(config)` on a copy of the config, then saves it: a widget dragged on the bar |
| `appLibrary` | the installed apps, for the menu |
| `bar` | the bar, for a window placed by it (the notifications) |

## A panel, overlay or menu

`summon` loads the plugin if it has not loaded, and calls its `open(payload)`
with the payload as it was sent, a JSON string or "". Payloads sent while it
loads reach `open()` in order once it has. `hide` calls its `close()`. A
toggle asks its `opened`, when it has one, and otherwise goes by whether it
was summoned. `nova-shell shell call <id> <method> <arg>` calls any method of
the loaded object and answers what it returns: `ok` for nothing, `unknown`
when the plugin has not loaded or has no such method, `error` when it throws.
A plugin of any kind can also take calls of its own, with an `IpcHandler`
whose target `nova-shell` names (`nova-shell -q nova.indicators refresh`).

A panel that fails to load says why in the log and is taken off the summoned
list. One switched off while open loses its loader; switched on again, it
stays closed until it is summoned.

A bar widget with a panel of its own is built on `Ui/Panel.qml`, which keeps
`opened`, `open()` and `close()`. For those the shell passes `summon`, `hide`
and the toggle to the bar, which picks the copy of the widget on the screen
in use. The widget gives its card, a `PanelSurface`, as its `surface:`:
`Ui/Panel.qml` makes it as the panel opens and lets it go once it has faded
out (`Ui/CardLoader.qml`), so a bar holds no panel's window between
openings, on any screen. What must outlive a closing (a scan, a half-typed
password, a process) and what the card lists (the devices, the networks,
the streams, as last read) live on the widget, and the card only shows
them, so that its first frame already has them; the widget reaches into
the card through `surfaceItem`, null while there is none
(`tests/qml/panel-first-frame-test.qml` checks a first frame's rows). The media card is made the same way, in a `CardLoader` of its own,
and the bar's drag overlay in a `LazyLoader`, while it shows. A card whose
first frame comes later on a new window is made at login and kept instead,
with `kept: true` (the clock's and the network's on their Panel, the
tray's menu on its CardLoader; the bar's tooltip is a window of the bar's):
docs/performance.md has the times. Inside the card, a bare name is the
card's own property first (`open`, `widget`, `host`, `keys`, `bar`,
`close`), then the file's (Ui/CardLoader.qml).
`tests/unit/shell/idle-work.bats` fails on a window that the bar or a
service makes at login, other than those it lists.

## The plugins

Paths are under `plugins/`. Battery Life, the calendar, Mobile Data,
Notifications, Readouts, Screen Time and the bar have READMEs of their own,
linked from their names.

| Plugin | id | Kinds and entry points | What it is |
|---|---|---|---|
| Background | `nova.background` | service `background/Background.qml` | the desktop's background on every screen |
| [Bar](bar/README.md) | `nova.bar` | bar `bar/Bar.qml` | the bar along one edge of every screen |
| Active window | `nova.active-window` | widget `bar/widgets/ActiveWindow.qml` | the focused window's title |
| Indicators | `nova.indicators` | service `bar/widgets/RecorderSearch.qml`, widget `bar/widgets/Indicators.qml` | switches: recording, night light, do not disturb, Caffeine; the recorder looked for once for every screen |
| Keyboard layout | `nova.keyboard-layout` | service `bar/widgets/KeyboardLayoutSeat.qml`, widget `bar/widgets/KeyboardLayout.qml` | the layout's short code, with more than one layout, read once for every screen |
| Microphone | `nova.microphone` | widget `bar/widgets/Microphone.qml` | the default microphone, muted, or lit while an app records (`Commons/Privacy.qml`) |
| Privacy | `nova.privacy` | widget `bar/widgets/PrivacyIndicator.qml` | an icon for the camera, the microphone and screen sharing while an app uses it, its tooltip naming the apps, and nothing otherwise; a click opens Settings → Privacy |
| Spacer | `nova.spacer` | widget `bar/widgets/Spacer.qml` | room along the bar, of its entry's `size` |
| Nova update | `nova.system-update` | service `bar/widgets/SystemUpdateCheck.qml`, widget `bar/widgets/SystemUpdate.qml` | a badge while an update waits, asked once for every screen, and told what Settings → Software Update and the App Center's Updates find; a click opens Settings for Nova's, the App Center for the apps' alone |
| System tray | `nova.tray` | widget `bar/widgets/Tray.qml` | the tray, an icon for each app, any of which can be hidden (Settings → Menu Bar); its menu ends with Quit, which ends the app behind the icon (`nova-tray-quit`, offered only where it can) |
| Workspaces | `nova.workspaces` | widget `bar/widgets/Workspaces.qml` | Hyprland's workspaces |
| [Battery Life](batterylife/README.md) | `nova.batterylife` | service `batterylife/Service.qml`, widget `batterylife/BarWidget.qml` | how long the battery lasts; its page is `settings/BatteryLifeView.qml` |
| Calculator | `nova.calculator` | panel `calculator/Panel.qml` | the Calculator's window (`nova calculator`), its keys' sums made in `calculator/Keypad.js`; `calculator/Calculator.js` and `calculator/Qalc.qml` put a sum to `qalc` and read its answer, for it and the menu alike |
| [Calendar](calendar/README.md) | `nova.calendar` | service `calendar/Service.qml`, panel `calendar/Panel.qml` | the calendar's events and tasks, behind its window and the clock's card (`nova calendar`) |
| Screen picker | `nova.capture` | overlay `capture/Capture.qml` | the still of the screen that screenshots, screen recordings and text from the screen are picked on (`nova-capture-region`), kept loaded, with PRINT a key of its own |
| Clipboard | `nova.clipboard` | overlay `clipboard/Clipboard.qml` | the clipboard's history |
| Dictation | `nova.dictation` | panel `dictation/Dictation.qml` | speech to text: the pill, a client of `nova-dictationd` (`src/dictation`); the model's download, the paste, the microphone chosen for it and `nova dictation last` are `dictation/bin/dictation` (`nova dictation`) |
| Emojis | `nova.emojis` | overlay `emojis/Emojis.qml` | the emoji picker |
| File picker | `nova.file-picker` | service `file-picker/FilePicker.qml` | the window apps get when they ask for a file to open, a name to save under or a folder to choose, through the desktop portal (`nova.portal`) |
| Image picker | `nova.image-picker` | overlay `image-picker/ImagePicker.qml` | images to choose from, for `nova theme` (below) |
| Lock Screen | `nova.lock` | service `lock/Service.qml` | the lock screen (below) |
| Quick Look | `nova.preview` | panel `preview/Preview.qml` | the preview Files opens with Space: one file in a floating window, with its name and nothing else; `src/preview` (`nova-previewer`, Rust) answers Files on D-Bus, as GNOME Sushi did, and summons it |
| Nova menu | `nova.menu` | menu `menu/Menu.qml`, widget `menu/BarWidget.qml` | the menu and its button (below) |
| [Mobile Data](mobile-data/README.md) | `nova.mobile-data` | service `mobile-data/Service.qml`, widget `mobile-data/BarWidget.qml` | the mobile broadband signal, asked once for every screen, and its panel |
| [Notifications](notifications/README.md) | `nova.notifications` | service `notifications/Service.qml` | the notification server and its toasts, and do not disturb's hours; its page is `settings/NotificationsView.qml` |
| On-screen display | `nova.osd` | panel `osd/Osd.qml` | the card for volume, brightness and messages, a pill (`Ui/Pill.qml`, in a `Ui/PillWindow.qml`) whose volume card is the size of every pill, the dictation's too; it and the dictation pill share one place at the bottom of the screen, one at a time (`Commons/Bottom.qml`): a card takes it from the pill for its moment, and the pill is back after |
| Audio | `nova.audio` | widget `panels/audio/Panel.qml` | the volume, and its panel |
| Bluetooth | `nova.bluetooth` | widget `panels/bluetooth/Panel.qml` | Bluetooth, and its panel |
| Clock | `nova.clock` | widget `panels/clock/BarWidget.qml` | the date and time, and the month's card; switched off and on, and its 24-hour time and date set, on `settings/DateTimeView.qml` (and switched in Settings → Menu Bar too), and every time of day in the shell takes its hours from its format, or its `hours` for a format with none (`Commons/ClockFormat.js`); a right click walks its formats on those hours |
| Display | `nova.monitor` | widget `panels/monitor/Panel.qml` | the screens and their brightness, and their panel |
| Network | `nova.network` | widget `panels/network/Panel.qml` | the network link, and its panel |
| Power | `nova.power` | widget `panels/power/Panel.qml` | the battery's charge, and its panel |
| Weather | `nova.weather` | service `panels/weather/Forecast.qml`, widget `panels/weather/BarWidget.qml` | the weather, asked once for every screen, and the forecast's card; the time zone its place is in, for the computer's while that is set automatically: a place set at once, a guessed one once two of wttr.in's guesses in a row agree |
| Polkit Agent | `nova.polkit` | service `polkit/PolkitAgent.qml` | the password card when an app needs root (below) |
| Prompts | `nova.prompts` | service `prompts/Prompts.qml` | the card nova-sessiond asks on: an encrypted drive's passphrase, a Bluetooth pairing's code, a network's password (below) |
| [Screen Time](screentime/README.md) | `nova.screentime`, `nova.screentime-today` | service `screentime/Service.qml`; widget `screentime/BarWidget.qml`, a plugin of its own (`Today.manifest.json`) | time spent per app, and today's total on the bar while it records (off until switched on); its page is `settings/ScreenTimeView.qml` |
| [Readouts](readouts/README.md) | `nova.readouts` | service `readouts/Service.qml`, widgets `readouts/Cpu.qml`, `Graphics.qml`, `Memory.qml` | how busy the processor and graphics card are and how much memory is in use, on the bar (off until switched on) |
| Battery | `nova.battery` | service `services/battery/Service.qml` | the low-battery warning, the hibernate before the battery runs out, and the power mode |
| Idle | `nova.idle` | service `services/idle/Service.qml` | the lock after `idle.lock` in `shell.json`, and Caffeine |
| Volume and brightness keys | `nova.keys` | service `services/keys/Service.qml` | the volume, brightness and keyboard backlight keys, a monitor's brightness over DDC/CI one command at a time (`DdcDisplay.qml`), and the microphone's mute light |
| Media | `nova.media` | service `services/media/Service.qml`, widget `services/media/BarWidget.qml` | the MPRIS players, and what plays |
| Night Light | `nova.nightlight` | service `services/nightlight/Service.qml` | hyprsunset's colour temperature, and its schedule; its section is `settings/NightLightView.qml` |
| Network sign-in | `nova.network-portal` | service `services/network/Service.qml` | a notification when a network asks to sign in |
| Settings | `nova.settings` | panel `settings/Panel.qml` | Settings' window, and its search (below) |
| Welcome | `nova.welcome` | panel `settings/Welcome.qml` | a new account's welcome, made of Settings' parts (below) |
| App Center | `nova.store` | panel `store/Panel.qml` | the App Center's window, over `nova apps`' helpers (`nova apps store`; [apps.md](../../../docs/apps.md)); its Updates (`UpdatesPage.qml`, `AppUpdates.js`) runs `nova update --apps-only` through `Commons/UpdateRun.qml` |

Three have to do with the battery: Battery is the service behind the warning
and the power mode, Power the bar's button and panel, and Battery Life the
record of how long a charge lasts. The power modes the last two offer, and
Settings → Performance, are `Commons/PowerModes.qml`'s, read once for all
three while one of them is open.

Three show what uses the camera, the microphone and the screen: the privacy
indicator, the Microphone widget's light and Settings → Privacy. All three
go by `Commons/Privacy.qml`, which works while one of them holds it. It
binds only PipeWire's links from a microphone, a camera or a screen shared
through the portal to an app's stream, and the nodes at their ends; a link
that carries data now is a use (a level meter, a filter's input and a
recording of what plays are not), and `nova-sessiond`'s camera file adds the
apps that open a camera's device themselves. The Microphone widget lights
while a recording is heard through a default microphone that is on, and the
indicator leaves the microphone to it only then, so that no recording is
hidden. None of the three changes what an app records: WirePlumber would
keep a stream's mute for the app's next recordings. Settings → Privacy's
permissions are the desktop portal's permission store's, through
`nova privacy`.

## Notes on some plugins

### Screen picker

`nova-capture-region` asks with `nova-shell nova.capture pick <mode> <fifo>
<token>` (smart, region or windows; the token is `NOVA_CAPTURE_PICK`, or
`-`), and reads the answer from the FIFO it made: the region as slurp writes
one, "X,Y WxH", or a blank line for a pick given up. Every screen's still is
a `ScreencopyView` taken as the pick starts, and nothing is drawn on it until
it has come, so that no dimming is in it. The still stays, bare, after the
answer, for grim to take the region from, until `thaw <fifo>`, or ten
seconds; a `thaw` while it is picked gives the pick up. `waiting <fifo>`
says whether the request is still being answered, which the caller asks
every ten seconds, and gives up on a "no", or on three without an answer. A
request while another's still is held waits for it to go; one while a pick
is under way replaces that pick's request, which is told it was given up.
The windows and screens offered are `nova-capture-region --layout`'s.

PRINT is the plugin's global shortcut, while the shell's backgrounds are on
screen (`data/hypr/keys/capture.lua`): it freezes the screen at once and
starts `nova-capture-screenshot` with a token of its own, whose request, when
it comes, joins the pick under way, or is given what it came to; no request
without that token is. Without the shell, PRINT starts the command, which
picks with hyprpicker and slurp, as it does when the shell does not answer.

### Image picker

`nova theme` opens it with the `image-picker` IPC target, whose `open` takes
the request as seven words: the folders to list when there are no rows (`nova
theme` sends ""), the rows (a line per image, its path and its thumbnail's
apart by a tab, the lot in base64 to cross the command line), the image to
start on, the answer file, the done file, and whether to show names and a
search field (`true` or `false`). From inside the shell, summon
`nova.image-picker` with the same request as JSON: `imageDirs`, `imageRows`,
`selectedImage`, `selectionFile`, `doneFile`, `showLabels`, `filterable`.

A row's thumbnail is shown from a copy (`Commons/Pictures.qml`), as the
rows come from whoever asks, but for one of nova-theme's own, by its exact
path in its state folder (`<state>/nova/thumbnails/<16 hex digits>.jpg`,
`Commons/ThemeThumbnails.js`, the rule Settings' tiles are held to too),
which is shown as it is: the background and theme pickers open with no
copies to wait for.

The answer goes through files the caller makes: the chosen path is written
to the answer file and then the done file is made, which is what the caller
waits for; a request dismissed, or replaced by another, gets its done file
alone. The picker is kept loaded, so its window is there at once.

### Lock screen

Wayland's session lock (`WlSessionLock`) holds the session and puts the lock
view on every screen, a display plugged in under the lock included: Quickshell
makes it a surface of its own as it comes, and Hyprland draws no window under
the lock on any screen (Nova never sets `misc:session_lock_xray`), so the new
display shows Hyprland's own dark placeholder for a moment (its picture for a
screen with no lock surface yet), then the lock, never the desktop.
`nova-shell lock status` lists the screens covered (`coveredScreens`). The
password goes through the PAM service
`nova-lock-password`; once the boot's first unlock is done, a finger can
unlock too, through `nova-lock-fingerprint`. An autologin session locks
before anything shows, which is why the lock has no off: the bar and the
desktop wait for the boot's lock (`Commons/BootLock.qml`), the shell makes
only the services marked `first` until the lock is drawn, and what reads the
login keyring of itself, the calendar's sync, waits for the boot's first
unlock, whose password opens it (`BootLock.unlocked`). logind hears how
the lock is (the session's LockedHint, `lock/LockedHint.qml`, said again to a
logind started anew), and its Lock (`loginctl lock-session`) locks, through
nova-sessiond; its Unlock opens nothing, as only the password or the finger
may. The session is the one Hyprland runs in, `$XDG_SESSION_ID`, or logind's
`auto` without it.

Every lock gives the screens 500 ms to settle before it asks the compositor,
as a lid or a dock moves them. The lock before a sleep (`nova-shell lock
now`: the lid shut with no other display, logind's PrepareForSleep) asks at
once where none has come or gone for that long, and cuts short the wait of a
lock already on its way. For 5 s after a wake (`Commons/Wake.qml`) a
fingerprint scan that fails at once, the reader not back yet, is tried again
within a second. `tests/qml/lock-sleep-test.qml` checks both, and `lock-screens-test.qml` the lock against screens that really come and go.

The view (`lock/LockView.qml`, the greeter's too) draws nothing over its
black surface until its picture is ready. That picture is the backdrop
`nova-theme` makes whenever the background changes
(`~/.local/state/nova/current/backdrop.ppm`, small and already blurred),
read in the first frame; without one, the background, blurred on the
graphics card, found in its folder's listing rather than read to be
looked for. The boot's lock and the greeter fade it in from black.
`tests/qml/lock-view-test.qml` reads its frames back, and
`lock-files-test.qml` checks which file it shows.

### Polkit agent

When an app needs root, a card over the dimmed screen asks for the password,
or for a finger while PAM waits on the reader, through Quickshell's polkit
agent (`Quickshell.Services.Polkit`). One card, one line: the sensor's glyph
and "Touch the sensor" while PAM waits on the reader, with a shake and "Not
recognised" when `pam_fprintd` says a finger did not match; a padlock and the
field once PAM asks for the password (after three misses, the reader's 15 s
or at once with the lid shut). `pam_fprintd` cannot listen for a password
while it waits for a finger, so the card offers one at a time. A request of
fprintd's own, to add or remove a finger, opens on the field: the program
asking holds the reader. A Return before PAM asks sends the password as soon
as it does. The empty field names the account whose
password it asks for, the identity polkit chose ("Password for andre"), and
says "Enter password" when polkit chose none. Nothing is asked while the screen is
locked: a request that starts then is cancelled at once, and the one on screen
when the lock comes up too, since a program behind the lock could otherwise
take the fingerprint reader and have the next touch "to unlock" authorise it.
The program asks again after the unlock. Locked is anything but the lock
service saying the session is open (its `sessionOpen`, which the drives'
mounting goes by too): before it has loaded, and after a shell restart until
it knows that no lock was left behind, which it asks on until it can tell.
`tests/qml/polkit-lock-test.qml` and `lock-stranded-test.qml` check it.

### Prompts

What nova-sessiond needs typed or confirmed is asked on the polkit card's
twin, in the same colours (the theme's `[polkit]`): an encrypted drive's
passphrase, a Bluetooth pairing's code, a network's password. The shell
listens on `$XDG_RUNTIME_DIR/nova/prompts.sock`, in the user's private
runtime folder; a duty connects, and one connection is one dialog, a line of
JSON each way at a time (`prompts/PromptsModel.js`, and the duty's side in
`src/session/daemon/src/prompt.rs`). Answered, the card says "Checking..."
until the duty says done, or wrong, when it shakes and is answered again.
What is typed goes through the socket only, never a program's arguments or a
file. A second dialog waits for the first to end.

### Settings' search

The field at the top of Settings' sidebar finds a page by its name or by its
other words, and a section or a row by its title, its label, the line under
it or an option it offers. Typing anywhere in the window but a field or a
sheet starts a search, and Ctrl+F goes to the field; Up, Down and Return or
a click pick a result, which opens its page scrolled to that place and lit
for a second with the selected fill, drawn under the row: a row of a framed
group is lit inside the frame as Printers' chosen printer is, and marked
`found`, so the hairlines next to it hide (a row's `lit` stays the page's);
Escape clears the field, and a second one closes the window. Much of a page
shows only once its commands answer (Wi-Fi's addresses, Performance's
readings): for a moment after the pick, the page is scrolled to the row and
the row lit as it shows or moves; once the user scrolls, by any means (the
wheel, the touchpad, the scroll bar), the page stays where they put it, and
only the light follows the row. A row the page still does not show then is
said in a line under the page ("… is not shown now"); should it show while
the line is up, the line goes and the row is revealed.

Nothing keeps a list of what is on a page by hand. `SettingsSearch.js`
reads `Panel.qml` and the views it uses as text, and takes each page's
Component apart: a `title` given as plain text becomes a section, a `label`
given as plain text a row, with its `detail` and its options' labels
(written in it, or in a property it names, `options: root.providers`) as
words to find it by. An inline component (Privacy's `component Kind:
Section`) is read where it is used. It does so ahead of time, not as
Settings runs: `tools/settings-index` writes what it reads to
`settings/search-index.json`, which is committed, and `SettingsIndex.qml`
reads that file, once, a moment after the window opens (17 ms of the UI
thread, against 161 ms for reading the QML, then about 3 ms a key:
[docs/performance.md](../../../docs/performance.md#settings-opening-searching-and-changing)).
So a page added later, written as the others are, is found once
`tools/settings-index` has run again, with nothing more to do; until it
has, `tests/qml/settings-search-test.qml` fails, saying so. A row that says
when it shows (`visible:`) comes after one that always shows. A label
worked out as the page runs (a device's name) is not read, nor a button,
nor a sheet, nor a row that asks a question or says there is nothing; the
reader says what it left out and why, and
`tests/qml/settings-search-test.qml` checks that every label and title the
pages write is found, or left out, as often as it is written, and pins what
is left out. A page whose rows all come as it runs names a command that
lists them, as JSON with a `label` or a `description` (and a `section`) for
each: `property var searchCommand: ["nova-shortcuts", "--json"]` on its
view; it is run once, with the reading, and its rows added as it answers
(it runs under `timeout`: one that has not answered in five seconds is
stopped with whatever it started, as is one still running when Settings
unloads). A view that runs the command itself, as Keyboard Shortcuts does
for the list it shows, hands its answer over (its `answered` signal, to
`SettingsIndex.told()`), and the search takes the rows from that rather
than run the command again. Should the pages not read at all, the search
finds them by their names and other words, and says so once in the shell's
log. A page's other words are its `settings.<page>` aliases in
`menu.jsonc`, the very words the menu's search finds the page by: add one
there, and both find it.

### Welcome

A new account's welcome is a second plugin in Settings' directory
(`settings/Welcome.manifest.json`), so that its pages are Settings' own
parts (`WifiView`, `ThemeView`, `NightLightView`) and its changes Settings'
commands, run and read back by the same `SettingsState`; Chrome and VS Code
go in through nova update, followed by the same `UpdateRun` (Commons) as
the App Center's Updates. `WelcomeModel.js` says which pages come: each
only where it matters, judged as the page before is left, and nothing the installer has
asked (the keyboard, the account, the computer's name and time zone, a
fingerprint).

The window floats in the middle of the screen, and each page is one block
in the middle of the window, across and down, as far as Back and Continue
under it leave room; a page taller than the window starts at its top and
scrolls (`tests/qml/welcome-test.qml` checks both).

It opens at the first unlock of each start while the account has
`~/.local/state/nova/welcome-pending`, which comes with a new account from
Nova's skel (`nova welcome first`, from `nova-session-first-unlock`), and
takes the marker away as it closes, on any page (`nova welcome done`). So an
account made before the welcome existed never sees it, and one whose session
ended with it open sees it again. `nova welcome` opens it at any time.

### Nova menu

The menu's rows come from `menu.jsonc`: Nova's in `$NOVA_PATH/default`, and
the user's in `~/.config/nova`, laid over Nova's a field at a time; both are
read again when they change. An entry an earlier Nova had and this one does
not, which the user's may still name, is dropped as they are read
(`MenuModel.js`'s `RETIRED`). Every `when:` and `checked:` is a bash
expression, and they run as one script in plain bash whenever the menu
changes and each time it opens: with the session's environment (what uwsm read
from `/etc/profile` and `~/.profile`, and what the login shell sets, from
`~/.bash_profile` say, as the session started), not a login shell, so a change
to a profile reaches them at the next login, and an action at once. Those
about the shell's own state, written as Nova's
`menu.jsonc` writes them (do not disturb, Caffeine, Screen Time, the
see-through bar, and a screen recording running, as the bar's recording
indicator last found while it is on the bar), the shell answers itself, at
once (`MenuModel.js`'s `SHELL_ANSWERS`); a `when:` of an entry marked `"once":
true` (whether the computer is a laptop) is asked at the first opening and
kept. A row's `action:` runs in bash as a login shell. The menu
is kept loaded, so opening it is an IPC call to the running shell with
nothing to start.

Settings' pages are the `settings.*` entries of `menu.jsonc`, under an
action, so a search finds them and the list does not show them; their
aliases are Settings' own search's words for the page too. A search
lists one row for each thing its rows open, and so does the Apps menu
(`MenuModel.js`'s `oneEach`): two rows that open one desktop entry, by its
ID, or run one command, an Exec's field codes and quotes aside, are one, the
better one: an app with an icon, then the menu's own entry. So the App
Center's entry (`nova apps store %u`) stands for the menu's own App Center
in a search, and two entries of one command are one app; two apps of one
name that run two commands stay two. A search
from the root that reads as a sum or a conversion (`calculator/Calculator.js`
says which, and turns "in" into qalc's "to") is worked out at each key:
plain arithmetic by the menu itself (`Calculator.js`'s `quick`, which
prints what qalc would), the rest by a `qalc` that stays while the menu is
open (`calculator/Qalc.qml`), one sum at a time, and without currencies,
whose rates would need the network; qalc keeps its settings in
`$XDG_RUNTIME_DIR/nova/calculator`. Its answer is the first row: Return
copies it with `wl-copy`, Ctrl+Return opens the sum in the Calculator. While the next sum is worked out, the last answer
stays, and Return waits for the new one.
