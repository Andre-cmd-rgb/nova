# Settings

One window over the commands Nova already has. It keeps no settings of its
own: `nova-settings state` says what is set, a change is the command a person
would run, and the state is read again after it.

## A page

`pages.json` lists the pages, in the sidebar's order:

| Field | |
|---|---|
| `id` | `nova settings <id>` opens it |
| `label`, `icon` | as the sidebar shows it |
| `group` | pages with the same number stand together |
| `views` | the page's parts, each `<name>.qml` in this folder, one under another |
| `sections` | what of `nova-settings state` it shows; only that is read while it is open |
| `when` | what this computer must have: a key of the state's `has`, or `!key` for what it must not |
| `standsFor` | the page it is there in place of, on a computer without what that one needs: Settings asked for that opens this |
| `empty` | what the page says while none of its views shows |
| `service` | the plugin whose service must be on, or `!plugin` for one that must not; it goes before `when` |
| `words` | what else people call it, for the search |
| `also` | what else people call a section or a row of it, by its title or label: `{"Background": ["wallpaper"]}`. The search opens it there |

## A view

An item whose height follows from its width, made when its page opens and
destroyed when it closes. It names no window and no page. Right after it is
made it is given those of these properties it has; bind to them rather than
read them in `Component.onCompleted`:

| Property | |
|---|---|
| `property var info: ({})` | its section of the state: the page's first, or the one it names with `readonly property string section: "nightlight"`. `{}` where it could not be read: the page says so |
| `property var run: null` | `run(argv, changes)` runs a command. `changes` is what it sets, by path in `info` (`{"limit.on": true}`), or from the top of the state with a slash (`{"/bar.shown": []}`): it shows at once, and goes again if the command fails, which is said under the section it was made in |
| `property var reread: null` | `reread()` reads the page's sections again, after a change made without `run` |
| `property var sections: ({})` | all the page's sections by name, and `has` |
| `property var args: ({})` | what Settings was opened with: `{"page": "printers", "printer": "Office"}` |
| `property var shell: null` | for `shell.serviceFor(id)` and `shell.appLibrary` |
| `property bool seen: true` | false while the window is out of sight, on another workspace or behind the lock: nothing is scanned or read again and again then |
| `property Item overlayParent: null` | the `parent` of a `Sheet`, which goes over the whole window, at `z: 100` |
| `width` | |

A view that runs a change itself says so with `readonly property bool changing`:
left or closed meanwhile, it is destroyed once that is false. A `Process` says
that it runs only once it has started, so start it before the change is taken
off the view's own list.

Of a view's signals Settings hears three: `discoveryStarted()`, and the
Bluetooth scan stops once the page is gone; `finished()`, and the page is read
again; `checking()`, and the page's `FirmwareView` looks for updates too.

It is made of `Section`, with a `title` in capitals, holding `ListRow`, `Toggle`
and `Block` rows; a note or an adding button is the section's `footer`.
Details and questions go in a `Sheet`, and why something the view ran
itself failed in a `Failure`. Sections stand `Style.spacing.huge` apart.

The search reads titles, labels, details and options written as plain text in
the QML (`SettingsSearch.js`). A view whose rows come as it runs names a
command that lists them as JSON: `property var searchCommand: ["nova-shortcuts", "--json"]`.

## A section of the state

`read_<section>` in `nova-settings` prints it as JSON. What it cannot read it
says with `ask "the fonts" <command>`, and gives the rest.
