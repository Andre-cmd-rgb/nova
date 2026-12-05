# The App Center

One window to find apps, install them, keep them up to date, open them and remove them: **App Center** in the menu, or `nova apps store`. Everything it does, `nova apps` does in a terminal.

## Using it

- **Discover** starts with the best-known apps (a browser, VS Code, Steam, Spotify), then a hand-picked few of each kind. The sidebar has the kinds, **Installed** and **Updates**.
- **Updates** lists each app that has a newer version, with the version you have and the new one, and how many beside it in the sidebar: **Update** for one, **Update All** for every one. Each says how far it is while it installs, and one that could not be updated says why, with Update to try again. **Stop** ends an update that runs: a build, a download or a password being asked at once, the install once it is through; what it did not get to stays in the list. Nova's own update waits for the apps', and can go once they stop. What it found is kept for half an hour, as the bar's badge keeps it; **Check Again** asks now, and so does the end of an update. `nova apps store --updates` opens it.
- **Update Flathub apps automatically**, at the bottom of Updates, is on unless you turn it off: once a day Flathub's apps update by themselves, with no password, as an App Store's do. Not while the computer is offline, on battery or on a metered connection (a phone's hotspot), nor while Nova updates: it tries again a few hours later. An update cut short by the network or Flathub's servers is tried again then too; one that fails otherwise, or that has not got through for a week, says so in a notification, which opens Updates. Two days with the computer off start that week again, unless updates had already failed on three days. Update All waits for an automatic update under way, and says so. Chrome and VS Code still wait in Updates, as a change to their recipes is read first. `nova apps autoupdate off` turns it off from a terminal, and `nova apps autoupdate` says whether it is on.
- **Search** is at the top of the sidebar (Ctrl+F); Return opens the first app found.
- **An app's page** has its pictures, description, size and licence. **Get** installs it; **Open** starts it; **Remove…** asks once more. Where an app comes from more than one place, **From** picks which.
- **Also installs**, on an Arch app's page, lists what comes with the app so that it works, counted in its size: VLC's plugins, Lutris's helpers (it downloads its own Wine), virt-manager's QEMU. They go with the app when nothing else needs them.
- An install or an update carries on with the window closed; one that fails says why in a sentence.
- **Chrome after an install with no internet**: the computer installs it by itself once it is online. Until then its page says so, with no Get. Online, it waits for a connection that is not metered ("Waits for an unmetered connection.") and, after a try that did not work, tries again on its own ("Will try again later."): **Get** installs it now. Once the computer gives up, it says "It could not be installed.", with **Install Again**; Chrome installed any way clears that.
- A web page's `appstream://` link (Flathub's **Install** button) opens the app's page.

| Command | Does |
|---|---|
| `nova apps search <words>` | what the search finds, and where each comes from |
| `nova apps info <app>` | an app's facts |
| `nova apps install <app> [--from arch\|flathub\|nova]` | install it |
| `nova apps remove <app>` | remove it (a Flathub app's data in `~/.var/app/<id>` too) |
| `nova apps list` | the installed apps |
| `nova apps update` | bring Chrome, VS Code and Flathub's apps up to date |
| `nova apps autoupdate [on \| off]` | whether Flathub's apps update by themselves once a day (on unless turned off), or turn it on or off |
| `nova update --apps-only [--only <app>]` | the same, as Updates runs it: every app, or one (`google-chrome`, `visual-studio-code-bin` or a Flathub ID) |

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

<img src="images/store-updates.jpg" alt="The App Center at Updates: GIMP, Google Chrome, Krita and Visual Studio Code, each with the version installed and the new one and an Update button, Check Again and Update All at the top, Update Flathub apps automatically turned on under them, once a day while plugged in and on an unmetered connection, and 4 beside Updates in the sidebar" width="720">

- Nova's own updates are in Settings, and the apps' updates are in the App Center. [Settings → Software Update](updates.md) installs Nova's release, which brings Arch's apps with it: they are part of the system. The App Center's **Updates** has the apps outside it, Chrome and VS Code (built on your computer) and Flathub's. **`nova update`** in a terminal does both, with one password.
- Updating Chrome and VS Code asks for your password once, for both; Flathub's apps need none, and update by themselves once a day unless you turn that off. The system's Flathub installation needs no password for an update either (flatpak's own policy, for the person at the computer); where it would ask for one, the daily update leaves it for Updates. A recipe of Chrome's or VS Code's that changed more than its version waits in Updates, with **Review…**: it shows the change, and **Build** builds that recipe and no later one.
- Arch installs go through `pkexec /usr/lib/nova/nova-apps-apply`, which installs or removes one app from Arch's catalog, what its recipe adds and the graphics drivers it needs, never a library or a part of Nova.
- **Never a partial upgrade.** It installs with `pacman -S --needed`, never `-Sy`, against the release's pinned snapshot; it refuses while packages are behind their lists (update first), after an update that stopped halfway, and while another update or install runs. Chrome and VS Code, built on your computer, go in under the same rule when they go in on their own, without a release, however they are built: from Settings, the App Center, or `nova apps install` and `nova apps update` in a terminal, each goes in through `nova-update-apply --packages-only` (in a terminal, sudo asks for your password). From Settings, the App Center and `nova update`, each is built by a user of its own, which exists for that build alone and sees none of your files, settings or programs, in a folder only root can open; root takes it from there alone, copies it into a folder of its own, and checks and installs that copy. Nothing of yours, nor another account's build, can change it on the way, and the build asks you nothing: only the install asks for your password. That build is only for the session at the computer: over ssh, or from a session you switched away from, Chrome and VS Code are not built, and it says so. `nova apps install` and `nova apps update` in a terminal build it as you, in a folder of yours in `/tmp` that only you can open, by git and makepkg reading none of your own settings, as sudo, which installs it, does what your account tells it anyway. A Flatpak app never sees that folder unless it is given `/tmp` or the whole computer. One given your home folder or `~/.config` counts as a program outside the sandbox, though: it can change what your account runs, and so what you build and install in a terminal. Give that only to an app you trust as much as one you install from Arch.

## Not yet

- Release notes for app updates; ratings and reviews.
- Removing the data an Arch app keeps in your home (Flathub apps' data goes with them).
- Apps from the AUR, other than Chrome and VS Code.

How the App Center is built is in its [maintainer notes](../src/apps/README.md).
