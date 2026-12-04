# The App Center

One window to find apps, install them, open them and remove them: **App Center** in the menu, or `nova apps store`. Everything it does, `nova apps` does in a terminal.

## Using it

- **Discover** starts with the best-known apps (a browser, VS Code, Steam, Spotify), then a hand-picked few of each kind. The sidebar has the kinds and **Installed**.
- **Search** is at the top of the sidebar (Ctrl+F); Return opens the first app found.
- **An app's page** has its pictures, description, size and licence. **Get** installs it; **Open** starts it; **Remove…** asks once more. Where an app comes from more than one place, **From** picks which.
- **Also installs**, on an Arch app's page, lists what comes with the app so that it works, counted in its size: VLC's plugins, Lutris's helpers (it downloads its own Wine), virt-manager's QEMU. They go with the app when nothing else needs them.
- An install carries on with the window closed; one that fails says why in a sentence.
- A web page's `appstream://` link (Flathub's **Install** button) opens the app's page.

| Command | Does |
|---|---|
| `nova apps search <words>` | what the search finds, and where each comes from |
| `nova apps info <app>` | an app's facts |
| `nova apps install <app> [--from arch\|flathub\|nova]` | install it |
| `nova apps remove <app>` | remove it (a Flathub app's data in `~/.var/app/<id>` too) |
| `nova apps list` | the installed apps |
| `nova apps update` | bring Chrome, VS Code and Flathub's apps up to date |

An `<app>` is its ID (`org.gimp.GIMP`), package (`gimp`) or name (`chrome`).

## Where apps come from

| Source | What | Installed |
|---|---|---|
| Arch Linux | the release's own repositories | through pacman, with one password, and a snapshot before and after |
| Flathub | the apps on Flathub | into your own Flatpak installation, no password |
| Nova | Chrome and VS Code, built on your computer from their makers' releases | as an update installs them |

An app in more than one place is one app, and installs from Arch first: that is the version the release was tested with, it uses the system's theme, fonts and file dialogs, and it is usually far smaller (GIMP: 43 MB from Arch, 103 MB plus a 433 MB runtime from Flathub). Discord goes to Flathub first: it wants its newest release, which a pinned snapshot lags behind. Flathub has its own case: no password, often a newer version, a sandbox. **From** offers the other source.

The menu lists the apps you installed and Nova's own (Files, Text Editor, the terminal, Loupe, mpv), which come and update with Nova, each once: two desktop entries that run the same command are one row, and so are an entry of the menu and an app that open the same thing (the App Center). An app that came in only because another one needs it is a helper and stays out of the menu. Installing it from the App Center, or with `sudo pacman -D --asexplicit <package>`, makes it yours, and the menu shows it. The tools that come with Nova's own packages and are not apps (Limine's snapshot restore, CUPS's web page, a camera test tool) stay out too: `/usr/share/nova/default/launcher.hides` lists them, each with why.

## Games

- **Steam**, and any app that needs Vulkan, installs from Arch with the Vulkan driver for your graphics card (32-bit too for Steam), and nothing for a card you don't have.
- **Windows games** (Proton, Wine) get the kernel's `ntsync`; controllers work through `steam-devices`, and AppImages run.
- **With an NVIDIA card beside the integrated graphics**, a game whose desktop entry asks for the discrete GPU (Steam's does) starts on it when opened from the menu or the App Center ([power](power.md#the-discrete-gpu)); not yet from a `steam://` link, nor per game.
- **Flatpak games** get the NVIDIA runtime that matches the driver, kept in step at every update and login.
- Games are never see-through, and keep the screen on while fullscreen.
- `nova doctor` checks all of this (the 32-bit repository, its graphics drivers, NVIDIA's driver and its Flatpak runtime, `ntsync`, the controllers' rules) and says what fixes each problem it finds, most often `nova update`.

## Updates and privileges

- Nova has one updater: [Settings → Updates and `nova update`](updates.md) bring Arch's apps with the release, then Chrome and VS Code, then Flathub's. The App Center installs and removes; it updates nothing.
- Arch installs go through `pkexec /usr/lib/nova/nova-apps-apply`, which installs or removes one app from Arch's catalog, what its recipe adds and the graphics drivers it needs, never a library or a part of Nova.
- **Never a partial upgrade.** It installs with `pacman -S --needed`, never `-Sy`, against the release's pinned snapshot; it refuses while packages are behind their lists (update first), after an update that stopped halfway, and while another update or install runs. Chrome and VS Code, built on your computer, go in under the same rule when they go in on their own, without a release, however they are built: from Settings, the App Center, or `nova apps install` and `nova apps update` in a terminal, each goes in through `nova-update-apply --packages-only` (in a terminal, sudo asks for your password).

## Not yet

- Per-app updates and release notes; ratings and reviews.
- Removing the data an Arch app keeps in your home (Flathub apps' data goes with them).
- Apps from the AUR, other than Chrome and VS Code.

How the App Center is built is in its [maintainer notes](../src/apps/README.md).
