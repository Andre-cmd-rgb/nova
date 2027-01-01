# Nova shell

Nova's desktop is one [Quickshell](https://quickshell.org/) process, the
shell, which `nova-launch-shell` starts with the session and starts again
should it end. The bar, the lock screen, the notifications, the panels and the
windows are plugins inside it ([plugins/README.md](plugins/README.md)).

Its log is in the journal: `journalctl -b -t nova-shell -p warning`.

```
shell/
  shell.qml              wires the parts below together; the IPC
  greeter.qml            the login screen's entry point
  services/
    ShellJson.qml        shell.json, Nova's and the user's: the config in effect
    PluginRegistry.qml   which plugins there are and which are on, and the verbs
    Layout.js            what the verbs do to shell.json
    PluginServices.qml   a running object for each service that is on
    Panels.qml           a loader for each panel, overlay and menu that is on
    BarWidgets.qml       the bar widgets' components
    ShellKeys.qml        the keys Hyprland hands to the shell
  Commons/               what is there once: colours, sizes, shared watches
  Ui/                    the controls
  plugins/               everything the shell shows or runs
```

The desktop's picture comes first, then the bar with its widgets in it. Once
they are there, the services are made one after the other, then the panels that
stay loaded; any other window is loaded when it is opened and goes when it is
closed.

## The look

Everything takes its colours, sizes, corners and motion from `Commons`, and
its controls from `Ui`.

- **`Color`**: the theme's palette, made legible: text is at least 4.5:1 on
  what it is drawn on in every theme.
- **`Style`**: type sizes (`Style.font`), spacing on a grid of 4 px
  (`Style.spacing`, and `Style.space(px)` for a size of a component's own),
  corners, the fill of each state of a control, and motion (`Style.motion`).
  All of it grows with the text size, a part of shell.toml.
- **Motion**: `enter` (200 ms) for something opening, `leave` (130 ms) for it
  going, `quick` for a control's answer, `follow` for a level. With
  Hyprland's animations off each is 0, so nothing needs to ask; only what goes
  round and round asks `Style.motion.reduced` and stays still.
- **`Border`**: the edge of a control in each state, and the keyboard's ring.

| For | Use |
|---|---|
| a button, a switch, a choice of a few, a choice of many, a level | `Button`, `Toggle`, `ButtonGroup`, `Dropdown`, `LevelSlider` |
| a line to type in, a search | `TextField`, `SearchField` |
| the one thing a page or a sheet is for, and what cannot be taken back | `Button`'s `primary`, at most one in sight, and its `danger` |
| a page's settings | `Section`, with `ListRow` in it |
| a window's pages, down its side | `SidebarRow` |
| a line between two parts | `PanelSeparator`, `upright` down a side |
| a question or a small form over a window | `Sheet`, `ConfirmDialog` |
| a place with nothing in it | `EmptyState`: what to do, never that all is well |
| something that takes a while | `Spinner`, which shows after 300 ms, or `ProgressLine` |
| an app's picture | `RowIcon`, which takes it from a safe copy (`Commons/Pictures`) |
| a widget of the bar, and its card | `BarWidget`, `BarButton`; `Panel`, `PanelSurface` |

A new window moves its `contentItem` by `Style.nudge`, or some of its letters
lose a row of pixels at 125% and 150%.

Every control has a name and a role for a screen reader, shows the keyboard's
focus and works with Tab, the arrows, Space and Return. A new one is built on
`Pressable`, which does this.

Look at a change in the pictures CI takes (`shots`) of every window and panel:
`tools/qml-smoke` and `tools/shell-smoke`, dark and light, at scale 1 and 1.5,
on the made-up computer of `tests/qml/lib/scene.sh`.

## Pictures from apps

Any app can hand the shell a picture, as a tray icon or in a notification, and
a broken one must not stop the shell, nor the lock screen in it.
`alloc/`, the library `nova-launch-shell` preloads into Quickshell alone,
keeps pixels that are not what they say from Quickshell and pipes from Qt; a
file is drawn from a copy `Commons/Pictures` has made of it in a sandbox
(`Commons/picture-copy.sh`). The library also keeps the shell's memory small,
and its caches of compiled code where no app can write
(`~/.local/state/nova/shell-cache`).

## IPC

`nova-shell <target> <function> [<argument>...]` calls the running shell, and
never starts one. Plugins have targets of their own (`lock`,
`notifications`, ...); the shell's is `shell`:

| Call | Answer | |
|---|---|---|
| `ping` | `ok` | the shell answers |
| `summon <id> <payload>` | `ok`, `unknown` | open a panel, overlay or menu |
| `hide <id>` | | close it |
| `toggle <id> <payload>` | | one or the other |
| `togglePanelAt <section> <index>` | id, `unknown` | the bar panel at that place |
| `call <id> <method> <arg>` | its answer | a method of a loaded plugin |
| `reloadConfig` | `ok` | read `shell.json` again |
| `setPluginEnabled <id> <true or false>` | `ok`, an error | switch a plugin on or off |
| `putBarWidget <id> <placement>` | `ok`, an error | put a widget on the bar unless it is there |
| `moveBarWidget <id> <placement>` | `ok`, an error | move it |
| `setBarWidget <id> <key> <value> <selector>` | `ok`, an error | set one of its settings |
| `listPlugins` | JSON | every plugin, by name |

Payloads, placements and values are JSON:
`nova-shell shell summon nova.settings '{"page":"updates"}'`.

Nova's own keys are Hyprland global shortcuts, `nova:<name>`
(`services/ShellKeys.qml`; `hyprctl globalshortcuts` lists them), so that no
program is started for a key.

After an update `nova-restart-shell` starts the shell anew: it does not read
its files again as they change.

## shell.json

`~/.config/nova/shell.json` is the user's; without one, or with one that is no
config, the shell runs on `$NOVA_PATH/default/shell.json`. The two are never
merged.

```json
{
  "version": 1,
  "idle": { "lock": 300, "screenOff": 300, "screenOffOnBattery": 60 },
  "bar": {
    "transparent": false,
    "centerAnchor": "nova.clock",
    "layout": {
      "left": [{ "id": "nova.menu" }, { "id": "nova.workspaces" }],
      "center": [{ "id": "nova.clock", "format": "HH:mm" }],
      "right": [{ "id": "nova.audio" }]
    }
  },
  "plugins": [],
  "disabledPlugins": []
}
```

- `version` must be 1.
- A widget is on the bar while its entry is in `bar.layout` and not `"off":
  true`, which keeps its place. Its settings are on its entry.
- Any other plugin is on unless `disabledPlugins` lists it. One that is off by
  default is on while `plugins` names it.
- `idle`: seconds without use before the screen locks (`lock`), and before the
  screens go off under the lock, plugged in and on battery; 0 is never
  (`Commons/IdleTimes.js`).
- `nightlight`: `schedule` is `"off"`, `"sunset"` or `"hours"`, `from` and
  `to` as `"22:00"`, `temperature` in kelvin, 2500 to 5500.
- `doNotDisturb`: `schedule` is `"off"` or `"hours"`, with `from` and `to`.
- `timeZone.automatic`: the computer's time zone follows the weather's place.
- The clock's `format`, or its `hours` (12 or 24) where the format has none,
  is how every time of day is written (`Commons/ClockFormat.js`).
