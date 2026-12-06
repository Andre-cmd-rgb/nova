# Nova shell

The Nova desktop is one [Quickshell](https://quickshell.org/) process, the
shell, which runs for the whole session: Hyprland starts it at login through
`nova-launch-shell`. The bar, the lock screen, the notifications, the panels
and the overlays are all plugins **inside** it. So:

- a service shared by plugins runs once, in one process;
- opening a panel is an IPC call to a shell that is up already, with
  nothing to start.

Its log is in the journal as `nova-shell`, each line at its own level:
`journalctl -b -t nova-shell -p warning` lists its warnings and errors, and
`-p info` leaves out its debug lines. A line another program writes there
(PAM's) is at info. The entries carry the PID of the `sed` that writes them,
not the shell's, so look for them by `-t nova-shell`, not by `_PID`.

What is installed under `$NOVA_PATH/shell`:

```
shell/
  shell.qml              entry point (ShellRoot): wires the parts below; IPC
  greeter.qml            the greeter's entry point
  services/
    ShellJson.qml           shell.json, Nova's and the user's: the config in effect
    PluginRegistry.qml      reads the plugin index, answers what is on, and the verbs
    Layout.js               what the verbs do to shell.json's bar layout and lists
    PluginServices.qml      a running object for each service that is on
    Panels.qml              a loader for each panel, overlay and menu that is on
    BarWidgets.qml          the bar widgets' components
    AppLibrary.qml          the installed apps, sorted, launched and removed, for the menu
    AppSearch.js            which of them the menu lists, and in what order
    ShellKeys.qml           the menu, panel, notification and media keys, as Hyprland's global shortcuts
    app-library             a link to nova-app-library (app-library/, Rust), which reads the desktop entries
                            the menu hides (helper apps too), those for the discrete GPU, and the icons' files
  Commons/  Ui/             shared singletons and controls
  plugins/
    index.json              every manifest below, collected when Nova is built
    bar/ lock/ menu/ notifications/ panels/ services/ settings/ ...
```

Beside it, in `/usr/lib/nova`, the shell's allocator settings: `alloc/`, a
Rust library that `nova-launch-shell` preloads into Quickshell. It gives
Quickshell's jemalloc two arenas, not four a CPU, and no huge pages; it has
Qt draw the shell's windows without a depth or a stencil buffer (its
`getenv()` answers `QSG_NO_DEPTH_BUFFER` and `QSG_NO_STENCIL_BUFFER` when
the environment does not), which no window of the shell uses: no clipped
item is ever rotated. And it keeps the code the shell loads out of
`~/.cache`, which every app can write to (a Flatpak given `xdg-cache` too):
Qt's compiled QML and Mesa's shaders go to `~/.local/state/nova/shell-cache`,
made 0700 and refused, with every cache off, where a folder on the way to it
is a link or not the user's alone; Qt's own caches of shaders are off.
These answers come before the environment's: the shell keeps to its own
folder whatever the session sets for every other program's shaders. It
takes itself out of `LD_PRELOAD` as it loads, so the apps the shell starts
inherit none of it. A shell started without it keeps no cache at all, by
the DefaultEnv pragmas at the top of `shell.qml`. It also turns Quickshell's
crash handler off (`QS_DISABLE_CRASH_HANDLER`), which wrote its reports to
`~/.cache/quickshell/crashes` and started the shell again without the
library: a crash ends the shell, systemd-coredump records it in the journal
(`coredumpctl`), and `nova-launch-shell` starts it again, with the
library: whenever it ends, once it ran ten seconds, and five times a minute
at most when it ends sooner, as Quickshell's handler kept a shell that
crashed within ten seconds of starting from a crash loop.

The shell draws its text as the apps do, by FreeType, fitted to each
display's pixels (`//@ pragma NativeTextRendering` at the top of `shell.qml`
and `greeter.qml`): Qt Quick's own distance-field text is soft on a monitor
at scale 1 (`tests/unit/shell/text-rendering.bats`).

The plugins and what each one is are listed in [plugins/README.md](plugins/README.md).

## Plugins

Every plugin is Nova's own and ships in the `nova` package; there are no
plugins from anywhere else. Each declares itself in a `manifest.json` (or a
`<Name>.manifest.json` beside its QML, for the small bar widgets that share a
directory):

```json
{
  "id": "nova.clock",
  "name": "Clock",
  "description": "Date/time label with a calendar popup",
  "kinds": ["bar-widget"],
  "entryPoints": { "barWidget": "BarWidget.qml" }
}
```

What each field does is in [`plugins/README.md`](plugins/README.md).

The build collects them into `plugins/index.json` with
[`tools/plugin-index`](../../tools/plugin-index), which also checks them: a
missing field, an unknown kind, an entry point that does not exist or an id
used twice fails the build. The shell reads that one file at startup.

| Kind         | What it is                                         | Entry point  |
|--------------|----------------------------------------------------|--------------|
| `bar`        | the bar (`nova.bar`, the only one)                 | `bar`        |
| `bar-widget` | a component the bar drops into a section           | `barWidget`  |
| `panel`      | a floating window, summoned or kept (e.g. the OSD) | `panel`      |
| `overlay`    | a fullscreen overlay (e.g. the image picker)       | `overlay`    |
| `menu`       | a summoned menu surface                            | `menu`       |
| `service`    | a headless singleton                               | `service`    |

Services and plugins that set `keepLoaded: true` are loaded at startup;
the windows that do, the windows the services and the bar make, and the
Timers that run all the time are listed, with why, in
[`tests/unit/shell/idle-work.bats`](../../tests/unit/shell/idle-work.bats).
In a session nobody signed into, "at startup" waits for the boot's lock:
the services marked `first` come with it, and the rest once it is drawn
(`Commons/BootLock.qml`).
Other panels, overlays and menus load when they are summoned, and stay
loaded until the shell hides them (`hide`, or `toggle` while open); a
second after the last window closes, the shell collects what they held
(a collection stops what is on screen, so it waits for none to be open).
One that closes its own window stays loaded unless it tells the shell, as
Nova's do with `shell.hide`.

Entry points may declare `shell`, `manifest` and, for a panel paired with a
service, `service`; the shell sets each one it finds. Bar widgets get the bar as `bar`, and reach the
shell's services with `bar.shell.serviceFor(id)`.

## IPC

The shell answers two IPC targets of its own: `shell`, below, and
`image-picker`, whose `open` is how `nova theme` opens the image picker.
Plugins add theirs, such as the bar's `bar`.
[`nova-shell`](ipc/src/main.rs) passes a call on to the shell that is
running, and never starts one; `nova bar` and `nova menu` are made of these
calls. It is a program of its own (Rust) that writes the call to
Quickshell's IPC socket itself, as `qs ipc call` would, in about a
millisecond; what it does not read as Quickshell 0.3.2 writes it, it leaves
to `qs ipc`, with the same words and status either way
(`tests/unit/cli/shell-ipc.bats` compares the two against a real
Quickshell).

| Call                                           | Answer           | What it does                                              |
|------------------------------------------------|------------------|-----------------------------------------------------------|
| `ping`                                         | `ok`             | whether the shell answers                                 |
| `summon <id> <payloadJson>`                    | `ok` / `unknown` | load and open a panel, overlay or menu                    |
| `hide <id>`                                    | —                | close it                                                  |
| `toggle <id> <payloadJson>`                    | —                | hide it when open, summon it when not                     |
| `togglePanelAt <section> <index>`              | id / `unknown`   | toggle the bar panel at that position                     |
| `call <id> <method> <arg>`                     | string           | call a method on a loaded plugin                          |
| `reloadConfig`                                 | `ok`             | read `~/.config/nova/shell.json` again                    |
| `setPluginEnabled <id> <true\|false>`          | `ok` / error     | switch a plugin on or off (only `"true"` enables)         |
| `putBarWidget <id> <placementJson>`            | `ok` / error     | enable unless already on the bar                          |
| `moveBarWidget <id> <placementJson>`           | `ok` / error     | move a widget within or between sections                  |
| `setBarWidget <id> <key> <valueJson> <selectorJson>` | `ok` / error | set a widget entry's setting                             |
| `listPlugins`                                  | JSON             | every plugin, sorted by name                              |

```
nova-shell shell summon nova.settings '{"page":"updates"}'
nova-shell shell setPluginEnabled nova.screentime true
quickshell ipc -p $NOVA_PATH/shell call shell listPlugins
```

Most of Nova's own keys that ask something of the shell do not go through
the IPC: they are Hyprland global shortcuts, `nova:<name>`, which Hyprland
hands to the shell with no process started (`hl.dsp.global("nova:menu-root")`
in `data/hypr/keys/`). The volume, brightness and keyboard light keys are the
`nova.keys` service's; the menus (`menu-root`, `menu-apps`, `menu-system`,
`menu-toggle`, `menu-background`, `menu-theme`), the panels (`panel-audio`
and the others, `panel-right-1` to `9`), the notifications
(`notification-dismiss`, `-dismiss-all`, `-open`, `-history`) and the media
player (`media-play-pause`, `media-next`, `media-previous`,
`media-next-player`) are `services/ShellKeys.qml`'s, which makes the same
calls as the IPC verbs above. `hyprctl globalshortcuts` lists them all. A key
of your own can use them too, or the command, which still works.

`nova-restart-shell` stops the running shell and starts a fresh one; the shell
does not reload itself when its files change, so a package upgrade restarts it.

## Persisted state

There is one user config file, `~/.config/nova/shell.json`. Without one the
shell uses `$NOVA_PATH/default/shell.json` verbatim; once you customize
anything, your file is authoritative and defaults are **not** merged back in.

```json
{
  "version": 1,
  "idle": { "lock": 300, "screenOff": 300, "screenOffOnBattery": 60 },
  "bar": {
    "transparent": false,
    "centerAnchor": "nova.clock",
    "layout": {
      "left":   [ { "id": "nova.menu" }, { "id": "nova.workspaces" } ],
      "center": [ { "id": "nova.clock", "format": "HH:mm" } ],
      "right":  [ { "id": "nova.audio" } ]
    }
  },
  "plugins": [],
  "disabledPlugins": []
}
```

1. **`version: 1` is required.** The shell falls back to the defaults rather
   than load an unknown version.
2. **A widget is on the bar while its entry is in `bar.layout` and not
   marked `"off": true`.** Switched off, a widget keeps its entry, marked
   so, and comes back to the same place when it is switched on again.
   Settings are inline on the entry; there are no per-plugin settings files.
   A widget Nova's own bar gained after people had bars of their own (the
   privacy indicator) is put once in a bar of one's own that names it
   nowhere, where Nova's bar has it, as the file is read
   (`services/Layout.js`'s `ADDED`), and recorded in `bar.added`: switched
   off, it keeps its entry, and so stays off; taken out, it stays out.
3. **Everything else is on unless switched off,** which is recorded in
   `disabledPlugins[]`. A plugin whose manifest says `"enabledByDefault":
   false` (Screen Time) is the other way round: on only while `shell.json`
   names it, in the bar or in `plugins[]`, and not marked off. One that says `"alwaysOn": true`
   (the bar, the lock) cannot be switched off. A plugin an earlier Nova had
   and this one does not is dropped from all three as the file is read, and
   so from the file at its next save (`services/Layout.js`'s `RETIRED`).
4. **`idle.lock`** is the seconds unused before the screen locks, with
   nothing before it; **`idle.screenOff`** and **`idle.screenOffOnBattery`**
   are the seconds the screens stay on under the lock after the last key,
   plugged in and on battery. 0 is never. A value that is not a number
   (none, `null`, `"600"`) is the default, 300, 300 and 60, Nova's
   shell.json's: the shell, Settings and `nova idle` read it the same way
   (`Commons/IdleTimes.js`). A time an earlier Nova had there and this one
   does not is dropped as the file is read, and so from the file at its
   next save (`services/Layout.js`'s `IDLE_RETIRED`).
5. **`nightlight`** is the night light's schedule and warmth, which `nova
   nightlight schedule` and `nova nightlight warmth` set: `schedule` is
   `"off"`, `"sunset"` or `"hours"`, `from` and `to` the hours as `"22:00"`,
   `temperature` the night's kelvin, 2500 to 5500 (4000 unless set).
6. **`doNotDisturb`** is the hours do not disturb holds every day, which `nova
   notification schedule` sets: `schedule` is `"off"` or `"hours"`, `from`
   and `to` the hours as `"22:00"`.
7. **`timeZone.automatic`**, `true` once Settings → Date & Time or `nova
   time zone automatic on` turns it on, sets the computer's time zone from
   the weather's place: the zone Open-Meteo answers in goes to `nova time
   zone --automatic` (`plugins/panels/weather/Forecast.qml`), for a place
   set at once, for one guessed from the internet address once two of
   wttr.in's guesses in a row agree on it, a refresh apart. It needs the
   weather in the bar, and an administrator's account (`nova time --json`'s
   `canAutomaticZone`), which may set the zone with no password asked; for
   an account that is not an administrator's, `nova time` turns it off and
   says so. An administrator's change refused for now, while another
   session is in front or timedated does not answer (`nova time` exits 75),
   is tried again at the next vote for that zone, a guess's or any answer
   about a place set, and not at a vote for another; one that fails
   otherwise (a zone this computer's tzdata lacks) is not tried again until
   another zone has been agreed on. A new place starts its count afresh. A
   zone picked by hand turns it off.
8. **The clock's `format`** (`nova.clock`'s entry in `bar.layout`, the first
   not `off`, else the first that is: a clock taken off the bar keeps its
   hours; a bare `"nova.clock"` is one with Nova's format) gives every time
   of day the shell shows its hours: the calendar, Night Light's and Do Not
   Disturb's hours, Battery's and Screen Time's charts, the file picker and
   the clipboard's pictures take 24 or 12 from it
   (`Commons/ClockFormat.js`), and from its **`hours`** (12 or 24) for a
   format without any. The commands read it the same way
   (`nova-shell-config`'s `clock_hours`, through `nova-clock-time`):
   Super+Ctrl+Alt+T's notification and the mobile data's messages;
   `tests/qml/lib/clock-hours.json` holds the cases both answer alike.
   Settings → Date & Time's switches for 24-hour time and the date rewrite
   them; the clock's right click changes the format alone, on the same
   hours.
