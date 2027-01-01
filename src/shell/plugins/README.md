# Plugins

Everything the shell shows or runs is a plugin in this directory: the bar and
its widgets, the panels, overlays and menus, and the services that have no
window. All of them ship with Nova. How the shell is put together, its look
and its controls are in [../README.md](../README.md).

## The manifest

A plugin says what it is in a `manifest.json` in its directory, or in a
`<Name>.manifest.json` beside its QML where several share one. The package
build collects them into `index.json` and refuses a wrong one
([`tools/plugin-index`](../../../tools/plugin-index)).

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
| `keepLoaded: true` | a panel, overlay or menu that stays loaded, and so opens at once; from the start, or with `lazy: true` from its first opening. Only for one that is opened many times a day, or takes calls while it is closed |
| `enabledByDefault: false` | off until `shell.json` names it, in the bar or in `plugins` |
| `alwaysOn: true` | no off |
| `barWidget.defaultSection` | where the widget goes when switched on, if Nova's default layout does not have it; else the center |
| `barWidget.switchable: true` | Settings → Menu Bar has a switch for the widget; any other widget is always on the bar |

Settings lists a widget by `barWidget.displayName` (else `name`) and
`barWidget.description` (else `description`).

## Kinds and entry points

| Kind | Entry point | When it runs |
|---|---|---|
| `service` | `service` | one object while the plugin is on: made the moment it is switched on, destroyed when it is switched off |
| `panel`, `overlay`, `menu` | the same name | loaded when it is summoned, and gone when it is hidden, but for `keepLoaded` |
| `bar-widget` | `barWidget` | a component the bar puts in each slot of its layout that names the plugin |
| `bar` | `bar` | the bar, `nova.bar`, which the shell makes itself |

The shell loads the three window kinds alike. A plugin can have several: the
weather is a service and a bar widget, the calendar a service and a panel.

Switching a widget off takes it out of the bar; its component stays made.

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

Each screen's bar has a copy of every widget, so a widget starts no process,
watches no file and has no timer of its own. Its plugin's service does, once
for all the copies: the widget names it in `sharedId`, reads it as `shared` and
holds it while the copy lives (`Ui/ServiceHold.qml`). A service built on
`Ui/BarWidgetService.qml` works while a copy holds it (`wanted`), reads the
first copy's settings with `setting(name, fallback)`, and knows whether a
panel of theirs is open (`panelOpen`). A watch the rest of the shell shares is
a singleton in `Commons`.

## What a plugin can ask of the shell

| Member | |
|---|---|
| `serviceFor(id)` | another plugin's service, or null while that one is off or not made yet; a binding on it follows |
| `summon(id, payload)` | opens a panel, overlay or menu, or a bar widget's panel; false when the plugin is unknown, off, has nothing to open, or is a widget not in the bar |
| `hide(id)` | closes it |
| `shellConfig`, `barConfig` | the config in effect, and its `bar` part: read them, never change them; each is a new object when it changes |
| `updateEntryInline(id, settings)` | writes the plugin's own settings, all of them, into its entries in the bar layout, else into its entry in `plugins`; saves, and answers true, only when an entry changes |
| `appLibrary` | the installed apps and their icons (`menu/MenuApps.qml`); null until the bar is there |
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
in use.

## The plugins

Paths are under `plugins/`. A linked name has a README of its own.

| Plugin | id | Kinds and entry points | What it is |
|---|---|---|---|
| Background | `nova.background` | service `background/Background.qml` | the desktop's background on every screen |
| [Bar](bar/README.md) | `nova.bar` | bar `bar/Bar.qml` | the bar along the top of every screen |
| Active window | `nova.active-window` | widget `bar/widgets/ActiveWindow.qml` | the focused window's title |
| Indicators | `nova.indicators` | service `bar/widgets/RecorderSearch.qml`, widget `bar/widgets/Indicators.qml` | switches: recording, night light, do not disturb, Caffeine; the recorder looked for once for every screen |
| Keyboard layout | `nova.keyboard-layout` | service `bar/widgets/KeyboardLayoutSeat.qml`, widget `bar/widgets/KeyboardLayout.qml` | the layout's short code, with more than one layout, read once for every screen |
| Microphone | `nova.microphone` | widget `bar/widgets/Microphone.qml` | the default microphone, muted, or lit while an app records (`Commons/Privacy.qml`) |
| Privacy | `nova.privacy` | widget `bar/widgets/PrivacyIndicator.qml` | a mark while an app uses the camera, the microphone or the screen (`Commons/Privacy.qml`) |
| Spacer | `nova.spacer` | widget `bar/widgets/Spacer.qml` | room along the bar, of its entry's `size` |
| Nova update | `nova.system-update` | service `bar/widgets/SystemUpdateCheck.qml`, widget `bar/widgets/SystemUpdate.qml` | how many updates wait, as `~/.local/state/nova/updates.json` has it; a click opens Settings |
| System tray | `nova.tray` | widget `bar/widgets/Tray.qml` | an icon for each app that has one, any of which can be hidden |
| Workspaces | `nova.workspaces` | widget `bar/widgets/Workspaces.qml` | Hyprland's workspaces |
| Calculator | `nova.calculator` | panel `calculator/Panel.qml` | the Calculator's window (`nova calculator`); `calculator/Calculator.js` and `Qalc.qml` work out a sum for it and for the menu |
| [Calendar](calendar/README.md) | `nova.calendar` | service `calendar/Service.qml`, panel `calendar/Panel.qml` | the calendar's events and tasks, behind its window and the clock's card (`nova calendar`) |
| Screenshots | `nova.capture` | overlay `capture/Capture.qml` | the still of the screen that a screenshot, a recording or text to copy is picked on, and what was taken, in the corner (below) |
| Clipboard | `nova.clipboard` | overlay `clipboard/Clipboard.qml` | the clipboard's history |
| Dictation | `nova.dictation` | panel `dictation/Dictation.qml` | speech to text: the pill (`nova dictation`); there only with its own package |
| Emojis | `nova.emojis` | overlay `emojis/Emojis.qml` | the emoji picker |
| File picker | `nova.file-picker` | service `file-picker/FilePicker.qml` | the window apps get when they ask for a file to open, a name to save under or a folder to choose, through the desktop portal (`nova.portal`) |
| Image picker | `nova.image-picker` | overlay `image-picker/ImagePicker.qml` | images to choose from, for `nova theme` (below) |
| Lock Screen | `nova.lock` | service `lock/Service.qml` | the lock screen (below) |
| Quick Look | `nova.preview` | panel `preview/Preview.qml` | the preview Files opens with Space (`src/preview`) |
| Nova menu | `nova.menu` | menu `menu/Menu.qml`, widget `menu/BarWidget.qml` | the menu and its button (below) |
| [Notifications](notifications/README.md) | `nova.notifications` | service `notifications/Service.qml`, widget `notifications/Bell.qml` | the notification server, its toasts, the list of those that went by, and Do Not Disturb; its page is `settings/NotificationsView.qml` |
| On-screen display | `nova.osd` | panel `osd/Osd.qml` | the pill for volume, brightness and messages; it and the dictation's share one place, one at a time (`Commons/Bottom.qml`) |
| Audio | `nova.audio` | widget `panels/audio/Panel.qml` | the volume, and its panel |
| Bluetooth | `nova.bluetooth` | widget `panels/bluetooth/Panel.qml` | Bluetooth, and its panel |
| Clock | `nova.clock` | widget `panels/clock/BarWidget.qml` | the date and time, and the month's card |
| Display | `nova.monitor` | widget `panels/monitor/Panel.qml` | the screens and their brightness, and their panel |
| Network | `nova.network` | widget `panels/network/Panel.qml` | the network link, and its panel |
| Power | `nova.power` | widget `panels/power/Panel.qml` | the battery's charge, and its panel |
| Weather | `nova.weather` | service `panels/weather/Forecast.qml`, widget `panels/weather/BarWidget.qml` | the weather, and the forecast's card |
| Polkit Agent | `nova.polkit` | service `polkit/PolkitAgent.qml` | the password card when an app needs root (below) |
| Prompts | `nova.prompts` | service `prompts/Prompts.qml` | the card nova-sessiond asks on: an encrypted drive's passphrase, a Bluetooth pairing's code, a network's password (below) |
| [Readouts](readouts/README.md) | `nova.readouts`, `nova.cpu`, `nova.graphics`, `nova.memory` | service `readouts/Service.qml`, widgets `readouts/Cpu.qml`, `Graphics.qml`, `Memory.qml` | how busy the processor and graphics card are and how much memory is in use, on the bar (off until switched on) |
| Battery | `nova.battery` | service `services/battery/Service.qml` | the low-battery warning, the power mode, and the record of how long the battery lasts (`nova battery`), which `settings/BatteryLifeView.qml` shows |
| Idle | `nova.idle` | service `services/idle/Service.qml` | the lock after `idle.lock` in `shell.json`, and Caffeine |
| Volume and brightness keys | `nova.keys` | service `services/keys/Service.qml` | the volume, brightness and keyboard light keys, and the microphone's mute light |
| Media | `nova.media` | service `services/media/Service.qml`, widget `services/media/BarWidget.qml` | the MPRIS players, and what plays |
| Night Light | `nova.nightlight` | service `services/nightlight/Service.qml` | hyprsunset's colour temperature, and its schedule; its section is `settings/NightLightView.qml` |
| Network sign-in | `nova.network-portal` | service `services/network/Service.qml` | a notification when a network asks to sign in, and the Wi-Fi key |
| [Settings](settings/README.md) | `nova.settings` | panel `settings/Panel.qml` | Settings' window, and its search (below) |
| Welcome | `nova.welcome` | panel `settings/Welcome.qml` | what a new account sees first (below) |
| App Center | `nova.store` | panel `store/Panel.qml` | the App Center's window (`nova apps store`) |

## Notes on some plugins

### Screenshots

`PRINT`, or `nova-shell nova.capture pick "<purpose> [sound] [microphone]"`,
freezes every screen: grim writes a still of each to a folder of the pick's own,
and the picture is cut out of them. The purpose is `screenshot`, `record` or
`text`. Its command (`nova-capture-screenshot`, `-text`) is handed the folder and
what was picked, and takes the folder away; `nova.capture show <still> <file>`
puts what was saved in the corner. A recording starts once the stills are gone.
The pick ends, and the stills go, when the screen locks or a screen comes, goes
or moves.

### Image picker

`nova theme` opens it with the IPC target `image-picker` (`shell.qml`): a file
of rows, each a path and its thumbnail's, as thousands are more than a command
line takes. The chosen path is written to the answer file, and then the done
file is made, which the caller waits for; a request dismissed or replaced gets
its done file alone. Picking a background, it also sets what the theme takes its
colours from, gives one screen a picture of its own, and adds or drops a folder
of pictures (`folders.sh`).

### Lock screen

Wayland's session lock holds the session and covers every screen, one plugged
in under it included; a shell that dies leaves it locked, and the next one takes
the lock back. The password goes through the PAM service
`nova-lock-password`, and a finger through `nova-lock-fingerprint`. logind's
Lock locks; its Unlock opens nothing.

### Questions

Everything that asks something of the person at the computer does it on one
card, `prompts/PromptCard.qml`: it says what is asked and who asks. An app can
ask just before a Return it foresees, so for the first 0.8 s only Cancel and
typing do something, and a question that gives an app something starts on
Cancel, with nothing of its list picked: once something is, Return gives it. Two
ask on it:

- `polkit/PolkitAgent.qml`, for an app that needs root. While the screen is
  locked it refuses at once: what is typed or touched "to unlock" must not
  answer a program behind the lock.
- `prompts/Prompts.qml`, for nova-sessiond: a drive's passphrase, a Bluetooth
  pairing's code, a keyring's password, a screen to share. The daemon connects
  to `$XDG_RUNTIME_DIR/nova/prompts.sock`; one connection is one dialog, a line
  of JSON each way at a time (`prompts/PromptsModel.js`,
  `src/session/daemon/src/prompt.rs`).

### Settings' search

It finds a page, a section or a row by its words, which `tools/settings-index`
reads from the pages' QML into `settings/search-index.json` as Nova is built. A
page whose rows come as it runs names a command that lists them
(`searchCommand`), and a page's other words are in `settings/pages.json`.

### Welcome

A new account's welcome is a second plugin in Settings' directory
(`settings/Welcome.manifest.json`), as its look page sets what Settings'
Appearance does. Its pages are `look`, `keys` and `done` (`WelcomeModel.js`).
The session opens it at an account's first login (`nova welcome first`), and
`~/.local/state/nova/welcomed` says that it was shown; `nova welcome` opens
it at any time.

### Nova menu

Its rows come from `menu.jsonc`, Nova's in `$NOVA_PATH/default` with the user's
in `~/.config/nova` laid over it a field at a time. Every `when:` and
`checked:` is a bash expression, run as the menu opens; an `action:` runs in a
login shell. Settings' pages, and the words they are found by, are in
`settings/pages.json`, and the apps are what `app-library/` reads.
