# The App Center: maintainer notes

The list of apps (Rust, `src/`) and the helpers the window calls (`bin/`).
The window is the shell's (`src/shell/plugins/store/`), and what a user sees
is in [docs/apps.md](../../docs/apps.md).

| Part | Does |
|---|---|
| `nova-apps-catalog` | makes the list from Flathub's app list, Arch's (`archlinux-appstream-data`), what pacman's repositories have, and `data/packages`; again only when one of them changed. In `~/.local/state/nova/apps/`: `list.json`, each app in brief, which the window holds, and `pages/`, a file with the rest of each |
| `nova-apps-refresh` | fetches Flathub's list once it is a day old, as the window opens |
| `nova-apps-installed`, `-facts`, `-shots`, `-aur`, `-open` | what is installed; an app's size and what its sandbox lets through; its pictures; the AUR, asked only when somebody clicks; starting an app. The shell itself never reaches the network |
| `nova-apps-job` | an install, update or removal as a user service, in turn; each step is a line in `$XDG_RUNTIME_DIR/nova/apps/jobs`, which the window follows |
| `nova-apps-apply` | the root half, through pkexec (`org.nova.apps`) |
| `nova-apps-autoupdate` | Flathub's apps once a day, if somebody switched it on |

`data/featured` is the front page, and `data/packages` what the app lists do
not say; each has its grammar at its top, and a test reads both.

## What nova-apps-apply holds to

- **Names only.** It takes the names of packages, and asks pacman whether the
  repositories have them: no file, no address, no option.
- **Asked by name.** Any program can ask for it, so the question for the
  password names the packages (`PolkitModel.purpose()`).
- **Never a partial upgrade.** It never fetches newer package lists. When the
  system is behind its lists, or a mirror no longer has the version they name,
  nothing is installed and the App Center offers the system update.
- **Never the system.** An app is a package with a launcher entry, and the
  ones Nova or the computer stand on are refused. When what an app alone
  needed has one of them in it, only the app goes.
- **Never half done.** pacman runs in a scope of the system's own, which the
  end of the session does not stop, and holds off sleep and shutdown.

## One app, two places

An app that Flathub and the repositories both have is one entry. They are
matched by AppStream ID, by an ID one was known by, or by the same name with
the package's name in the ID; `data/packages` names the rest. The
repositories come first: the theme reaches them, they are updated with the
system, and they are the smaller download.
