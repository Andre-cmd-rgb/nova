# Nova bar

The bar along the top of every screen: a plugin of
[`nova-shell`](../../README.md), `nova.bar`, that the shell keeps running.
`Bar.qml` is the whole, `ScreenBar.qml` one screen's window, `Sections.qml`
its three sections and `WidgetSlot.qml` one widget's place; the rules they
follow are in `BarModel.js`. `widgets/` has the small widgets, each beside
its manifest. One with a panel is a plugin of its own, in `../panels/`.

## Setting it

The bar is the `bar` key of `~/.config/nova/shell.json`, and until there is
one of [Nova's own](../../../../data/defaults/shell.json). Drag a widget
along the bar to move it. Settings → Menu Bar and `nova bar` do the rest.

```json
"bar": {
  "transparent": true,
  "centerAnchor": "nova.clock",
  "layout": {
    "left": [{ "id": "nova.menu" }, { "id": "nova.workspaces" }, { "id": "nova.active-window", "maxWidth": 400 }],
    "center": [{ "id": "nova.indicators" }, { "id": "nova.clock", "format": "ddd d MMM HH:mm" }],
    "right": [{ "id": "nova.tray" }, { "id": "nova.network" }, { "id": "nova.audio" }, { "id": "nova.power" }]
  }
}
```

`centerAnchor` is in the exact middle of the screen, with the rest of the
centre on either side of it; `""` centres them all as one. Where a screen has
too little room, a title is cut shorter and the tray puts icons behind a
chevron; then the middle moves over; and last, widgets beside the centre go,
those that say an app looks, listens or records after all the others.

An entry marked `"off": true` keeps its place for when it is switched on
again. Settings has a switch for widgets whose manifest says
`"barWidget": { "switchable": true }`.

| Widget | Shows | Pointer |
|---|---|---|
| `nova.workspaces` | The workspaces | click: go there |
| `nova.active-window` | The focused window's title, `maxWidth` (280) at most | click: bring it forward · middle: close it |
| `nova.indicators` | Recording, night light, do not disturb and Caffeine, while on; the others too while the pointer is on the centre | click: switch |
| `nova.keyboard-layout` | The keyboard's layout, where it has several | click: the next |
| `nova.system-update` | How many updates wait | click: Settings → Software Update |
| `nova.privacy` | Which of the camera, the microphone and the screen an app uses | click: Settings → Privacy |
| `nova.microphone` | The microphone, lit while it records | click: mute · middle: the sound panel · wheel: volume |
| `nova.tray` | The apps' icons but those in `hidden` (`Commons/TrayKey.js`) | left, middle and wheel: the app's · right: its menu, with Quit; once more: closes it |
| `nova.spacer` | `size` pixels of nothing | |

Super+Ctrl and a number opens a panel of the right section. In one, Tab and
Shift+Tab go to the next and the one before.

Super+B goes to the bar (`nova-shell nova.bar keys`): the arrows along
everything on it, Return clicks, Down opens a panel or an app's menu, Escape
leaves.

## Your own widgets

A command, whose output the bar shows; it runs once, whatever the number of
screens:

```json
{ "id": "disk", "exec": "df --output=pcent / | tail -n 1", "interval": 600, "tooltip": "The disk in use", "onClick": "nova-launch-nautilus" }
```

With no `interval` (in seconds) it is not run again once it ends, so a
program that goes on can print a line each time something changes. A line of
JSON is read as Waybar's: `{"text": "91%", "tooltip": "Nearly full", "class": "active"}`,
where `active` is in the urgent colour. There are `onMiddleClick` and
`onRightClick` too.

Or a QML file, `{ "id": "notes", "source": "~/.config/nova/notes.qml" }`: an
`Item` with an `implicitWidth` and an `implicitHeight`, which is handed
`bar`, `widgetId` and `settings` (its entry), each if it declares it.

## What a widget reads on `bar`

- `textColour`, `urgent`, `background`, `foreground`, `fontFamily`,
  `thickness`: how things look now;
- `run(command)`: runs it with bash;
- `tip.ask(item, text)` and `tip.withdraw(item)`: the tooltip, while
  `item.pointedAt`;
- `claimPopup(owner, open, keys)` and `popup`: the one card or panel that is
  open, and the item in it that hears the keys;
- `nextPanel(owner, step)`, `copiesOf(id)`: the panel beside one, and a
  widget's copies, one for each screen;
- `shell.serviceFor(id)`: a service, which `BarWidget`'s `sharedId` holds.

`BarButton` and `BarIcon` (`qs.Ui`) do all of this for a widget. One that can
do with less room says so with `leastWidth`, one that is to go last with
`vital`, one with a panel sets how wide the mark under it is with
`markLength`, or what of it the mark is under with `markUnder`, and one whose
card covers the centre says `hidesPeek`. A button with a menu says which click
opens it with `menuClick`.
