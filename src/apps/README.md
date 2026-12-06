# The App Center: maintainer notes

The App Center's catalog (Rust, `src/`) and its helpers (`bin/`), which
`nova apps` runs too; the window is the shell's (`src/shell/plugins/store/`).
What users see is in [docs/apps.md](../../docs/apps.md).

<!-- Moved from docs/apps.md (RC15 docs rewrite): the parts that are about how
     the App Center is built rather than how it is used. -->

## How it is built

| Part | Does |
|---|---|
| `nova-apps-catalog` (Rust, `src/apps/`) | reads Flathub's catalog (from whichever installation fetched it last), Arch's (`/usr/share/swcatalog`), the repositories' package lists and the front page, and writes what the window and the commands read into `~/.local/state/nova/apps/` (not the cache, which Flatpak gives an app whole: an entry's desktop file is what Open runs; an older Nova's `~/.cache/nova/apps/`, 47 MB on the ThinkPad P1, is never read, and its files go: only the names Nova wrote there, a file where Nova wrote a file and a folder once it is empty, no link followed or removed, `src/old_cache.rs`), through `nova-sd`'s `Folder` (`~/.local/state/nova` followed as it is, where its user made it a link, and `apps/` never through one), made again only when one of those changed: `catalog.json`, every app whole, which `nova apps info` and the installs read; `list.json` (`nova-apps-catalog --list` prints its path), each app with only what lists and search use, which the window reads; and `pages/`, a file for each app with all of it, which the window reads when an app's page opens, so that it does not hold every app's description and pictures (parsing the 6.9 MB catalog took 59 MB of memory, the 1.9 MB list 20). Arch's icons are JPEG XL; the ones the catalog needs are made PNGs once, with `vipsthumbnail`, an icon several apps share once for all of them. The catalogs are read and parsed, and pacman and flatpak asked, side by side (`sources.rs`): made again, it takes 0.9 s on the ThinkPad P1, 2.2 s one part after another, and 3.0 s with every icon to make, 6.6 s before. |
| `nova-apps-installed`, `nova-apps-list`, `nova-apps-search` | answered by `nova-apps-catalog` itself (`--installed`, `--list-installed`, `--search`; `src/installed.rs`, `src/query.rs`), the scripts only its names and usage. What is installed: Flathub's apps and runtimes, every package, Nova's own; and Chrome's state after an install that could not build it, from the browser service's marks (`/var/lib/nova/browser-pending`, `browser-failed`) and NetworkManager's word, as the service reads it: to come once online, waiting for an unmetered connection, to be tried again later, or given up on. A pacman hook (`hooks/`) clears `browser-failed` once Chrome is in, however it came. flatpak and pacman are asked side by side, each only where the answer needs it; the list and search read `list.json`, which has every field they use, and score and order as the window does. `tests/unit/apps/catalog-commands.bats` checks them, byte for byte, against the jq versions they replace (`tests/unit/apps/fixtures/jq/`) |
| `nova-apps-behind` | the apps that have an update, for Updates: Chrome and VS Code against their AUR recipes (`nova apps install --behind`), Flathub's in each installation (`flatpak remote-ls --updates`), with both versions; apps from Arch move with Nova's release, which Settings → Software Update installs. Each answer is kept half an hour in `$XDG_RUNTIME_DIR/nova/`, through `nova-files` (not in `~/.cache`, where an app could keep one that hides an update): the AUR's by `nova apps install` (`aur-versions`, which `nova update --check` shares), Flathub's here while the installation's apps are the ones it was for; `--refresh` (Check Again, a run that ended) asks both anew |
| `nova-apps-autoupdate` (`src/cli/bin/`) | Updates' "Update Flathub apps automatically", on unless `~/.config/nova/flathub-auto-update` says `off`; `--run` is its user timer's (`data/systemd/user/nova-apps-autoupdate.timer`), at most once a day, never offline, metered, or while Nova updates; a run cut short by what the next gets past (the network, Flathub's servers, by each of flatpak's failures) fails no unit, for a week from the first run that could not, begun again after two days with no run that could not while runs could not on fewer than three days |
| `nova-update-run --apps-only` | Updates' runs: `nova update --apps-only [--only <app>]`, a user service of its own, followed in `$XDG_RUNTIME_DIR/nova/update/apps.json`; the same service as Nova's update from Settings, one at a time. Chrome and VS Code are built first and go in with one authentication; Flathub's need none. A recipe that changed more than its version is held, and read in Updates (`nova apps install --review`) before Build runs it again with `--approve <app>=<commit>`: every file of the change as text, whatever the recipe's own `.gitattributes` say, which git does not read (`GIT_ATTR_SOURCE`, the empty tree), with no converter or diff program run (`--text --no-textconv --no-ext-diff`); the files it adds, deletes or changes the mode of named first (`--summary`), each added one whole, not as a rename; and every character a terminal would act on, or the App Center turn a line around at, written out (`\x1b`, `\u202e`). `--stop` is Updates' Stop: the run ends as soon as it safely can, "cancelled" |
| `nova-apps-refresh` | fetches Flathub's catalog again once it is a day old, as the window opens; adds Flathub first, from the file Nova ships with Flathub's key (`data/flathub.flatpakrepo`; CI warns half a year before that key expires: [releasing.md](../../docs/releasing.md#flathubs-key)) |
| `nova-apps-run`, `nova-apps-job` | an install or a removal as a user service of its own (`nova-apps-<id>`), one at a time; how far it is, in `$XDG_RUNTIME_DIR/nova/apps/status.json`, its output in a log beside it |
| `nova-apps-apply` | the root half, for Arch, through pkexec: the app, its recipe's extras, and this computer's graphics drivers where it needs a Vulkan driver (`nova-hw-packages --needed-by`, in `data/hardware/bin/`: left to pick, pacman takes NVIDIA's on every computer) |
| `nova-apps-build` | Chrome or VS Code built from its AUR recipe by a user that exists for the build alone (systemd-run's `DynamicUser`, in `/var/cache/private/nova-apps-build`), at the recipe commit the account read and approved: `nova update`'s and the App Center's builds (`nova apps install --build`), through pkexec (`org.nova.apps-build`, which asks nothing at the computer, as it installs nothing; elsewhere, over ssh or from a session switched away from, `nova apps install` says the app is not built), and `nova-browser-install`'s, as root. The proxy comes on stdin and goes to the build in a file only root reads, never on a command line. One at a time, under a lock only root can open; stopped within a second once its caller is gone (Stop, the stall watch), and never begun for one gone already. Once the build is over, the package is moved into root's folder for whoever asked (`/var/cache/nova-apps-built/<user ID>/<app>`) and the build user's folder is wiped: no build can change another's package. `nova-update-apply` takes one handed through pkexec from the caller's folder alone, `--keep` from root's. Tests: `tests/unit/apps/build.bats` |
| `nova-apps-shots`, `nova-apps-size` | an app's pictures, downloaded into `~/.local/state/nova/apps/shots` (one not shown for 30 days goes), each said as soon as it is there, the ones kept first, so that the page draws each as it comes rather than all once the slowest is in, and what an Arch package would add, with the extras and drivers `nova-apps-apply` would install: the shell itself reads files and never the network |
| `src/shell/plugins/store/` | the window |

Measured on the ThinkPad P1 Gen 4i: the catalog takes 3.1 s the first time (most of it the icons), 1.5 s when Flathub's catalog changed, and 1 ms when nothing did; its catalog is 6.9 MB and its list 1.9 MB. What is installed is read in 27 ms (102 ms as jq calls), the installed apps listed in 28 ms (180), and a search answered in 23 ms (388 ms for one word, 544 for two).

## Recipes

`data/recipes`, installed root-owned at `/usr/share/nova/apps/recipes`, says per Arch package what Arch's own dependencies leave out; its header has the grammar:

- `prefer flathub` (or `arch`): where the App Center offers the app from first. Discord wants its newest release, which Flathub has the day it is out.
- `with`: packages installed with it, marked as dependencies. One the release's repositories lack is left out, alike by the catalog (the page's "Also installs"), `nova-apps-size` and `nova-apps-apply`. All three go by the package's own name alone, never by what a package provides; a test runs the two scripts on one pacman, and the catalog's unit test has the same case. Removing the app takes an extra with it only when no other installed app's recipe names it and nothing that stays needs or may use it (pacman lists an optional dependency in no Required By).
- `skip`: an optional dependency left out on purpose, with why after `#`.
- `after enable-socket <unit>`: the one step done as root once the app is in, for a socket a package installed ships. No step puts an account in a group.

`nova-apps-apply` reads the file only from there, a plain file only root can write, and takes from it nothing but package names and that step; anything else stops the install before anything changes. `tests/unit/apps/apply.bats` checks the shipped file against it, and `tools/apps-recipes-check` says when an optional dependency of a front-page app has neither a `with` nor a `skip`: a release stops on that, checked against the snapshot it pins, and CI warns of it against today's Arch.

## Never a partial upgrade

Arch is safe to install from only when the package lists and the installed packages are from the same moment. `nova-apps-apply`:

- installs with `pacman -S --needed`, never `-Sy`: it never reads newer lists, which would leave everything installed behind them. Nova pins Arch's repositories to the release's snapshot, so the lists on a system that is up to date are the ones its packages came from.
- reads the lists only where one is missing, as on a system installed from a stick; the pins make them the release's snapshot.
- installs nothing while the packages are behind their lists (`pacman -Qu`, leaving out what `IgnorePkg` holds back), as an update that did not finish leaves them: it says to update first. `nova update`'s repair (`nova-update-apply --repair`), the other root helper that installs from the pinned lists, keeps a copy of the same check, and a test runs both on the same state.
- installs nothing after an update that stopped halfway (its `.nova-prev` pins), nor while an update or another install runs (`/run/nova-update.lock`).

## Why a window of Nova's own

GNOME Software and KDE Discover were the alternatives. On Arch:

- **GNOME Software cannot install from Arch's repositories at all.** Arch builds it without PackageKit, the only way it has to reach pacman; it does Flathub and firmware only. It would also update Flathub's apps by itself, in the background: a second updater.
- **Discover reaches pacman only through PackageKit, which Arch's package calls "not recommended, use at your own risk".** PackageKit reads newer package lists by itself when it refreshes, and an install after that is the partial upgrade above. Discover also has an update notifier of its own, and on a Nova install pulls in 63 packages (160 MB) of KDE's libraries.
- Neither knows Nova's own apps, its pinned snapshot, its updater, or its look.

So the window is the shell's, as Settings is, and stands on small commands that `nova apps` runs too.

## The catalog's numbers

Of the 4,061 apps in the catalog on the day the App Center was built, 663
came from both Arch and Flathub, 717 from Arch alone and 2,679 from Flathub
alone.
