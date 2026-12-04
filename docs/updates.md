# Updates and going back

Nova updates as one piece, every two weeks, and every update can be undone. Nova's own updates are in Settings → **Software Update**, and the apps' updates are in the App Center's **Updates**.

## How updates work

Nova follows Arch Linux two weeks behind, tested:

1. On the 1st and the 15th of each month a release candidate is built and installed in a virtual machine.
2. Once it has been tried on real hardware, it becomes a release.
3. Your computer stays on its release's packages, and the Arch snapshot it was tested against, until you update.

A notification says when a release is out, and a badge stays in the bar until it is installed. The bar looks every six hours, once the computer is online again after a look that found it offline, and half an hour after a look that failed online; Software Update looks each time it opens, and what it finds shows on the badge at once. The badge also lights when Chrome or VS Code has an update: a click on it opens Software Update while Nova has one, and the App Center's Updates when only the apps do.

## Installing an update

<img src="images/software-update.jpg" alt="Settings at Software Update: Nova's version, the next release available with Release Notes and Update Now, and under it Apps, saying app updates are in the App Center, with Open App Center" width="720">

- **Settings → Software Update**, or a click on the badge, installs it with one password or fingerprint. It updates Nova alone; when apps have updates too, it says so, with a button to the App Center. **`nova update`** in a terminal installs the release and then the apps, with one password for both; `--system-only` leaves the apps, `--apps-only` does the apps alone, and `--dry-run` shows what would change.
- A snapshot is taken before and after, so you can [go back](#going-back).
- Afterwards the shell restarts on the new release, once pacman has all of it in: an update pacman stopped partway leaves the shell on the old release until the update that finishes it. A `pacman -Syu` of your own restarts nothing: log out and back in after it. Packages held with `IgnorePkg` stay held.
- An update that replaced the running kernel or NVIDIA's driver asks for a restart, and `nova doctor` says so until there is one, after a `pacman -Syu` of your own too: both ask `nova-system-restart-needed`.
- While it installs, the computer neither shuts down nor sleeps on a closed lid; it sleeps once the update is over. A sleep you ask for, the menu's Suspend or the power button, goes through: the update carries on after the wake. Closing the terminal or logging out does not stop it either: what it and pacman print, its warnings too, goes on into `/var/log/nova-update.log`. What comes after it as you stops with you, though: Flathub's apps are then brought up to date by their own daily update, the next `nova update`, or in the App Center.
- **Ctrl+C** while Chrome or VS Code is being built, before the release goes in, stops that build alone: what it had not built is left as it is, and Nova's update goes on. A build that hangs is stopped too, after ten minutes without a word (an hour at most); not while it may be asking you about a changed recipe, when it says, as the first of them begins, that Ctrl+C skips Chrome's and VS Code's builds.
- **Ctrl+C** in the terminal stops it, after the package pacman is at. Before pacman begins installing, nothing has changed; after, what is in stays in, the update stays unfinished, and the next `nova update` finishes it. pacman asks nothing, in a terminal as from Settings: `nova update` asks whether to apply the update, and pacman then takes the release's own answers (its defaults).
- On battery below 20% an update does not begin, as a battery that runs out halfway would leave it half done, and says so before it asks for your password: plug in a charger, any will do. The 20% are the bar's, counted from where your battery really runs out once Battery Life has learned it, up to a full battery: under a charge limit, which the bar counts up to, the update can say a point or two less than the bar, as what is left to run on is the same. An update that did not finish is finished all the same.

## Updating apps

The apps outside Nova's own packages are in the App Center's **Updates** (`nova apps store --updates`, or the menu's Update → Apps): each with the version you have and the new one, **Update** for one and **Update All**, and **Stop** while they update: Software Update waits for the apps' update, and stopping it lets Nova's go now. What it found is kept for half an hour, shared with the bar's badge; **Check Again** asks now.

- **Chrome and VS Code** are built on your computer from their AUR recipes, as neither may be redistributed, and go in with one password for both. A recipe that changed more than its version waits, with **Review…**: it shows the change, and **Build** builds that recipe. In a terminal, `nova update` shows it and asks. One that fails does not stop the others: it says why, with Update to try again.
- **Flathub's apps** update by themselves once a day, without a password, as an App Store's do: not offline, on battery, on a metered connection, or while Nova updates, when a later try does it. `nova update` and Update All wait for one under way, and say so. **Update Flathub apps automatically**, at the bottom of Updates, turns that off (`nova apps autoupdate off`); they are then updated there, or by `nova update`. The badge does not light for them.
- **Apps from Arch** are part of the system and move with each release, in Software Update.
- **Device firmware** is listed in Software Update, through fwupd (`nova update firmware`).
- Claude Code and Codex come through `mise`: `mise up` updates them.

## Release candidates

Settings → Software Update → **Test release candidates**, or `nova update --candidates on`, gets the next release two weeks early. `off` stops at the next final release, and so does a system installed from a candidate: it takes candidates only until a final release newer than it is out. Each says what is now true, and `nova update --candidates` alone says which releases this computer gets.

## Going back

Every change to the system's packages takes a snapshot first. The boot menu keeps the last three.

1. **Restart into the boot menu**: `nova recovery`, Settings → Software Update → Restart to recovery, or the menu's System → Restart to Recovery…. A key pressed in the first second of any start opens it too.
2. **Pick Snapshots**, then the system as it was before a change.
3. **Try it.** What you do in a snapshot lives in memory, and is gone at the next restart.
4. **To keep it**, take the notification's **Restore now**, or run `limine-snapper-restore`.

Snapshots hold the system, not `/home`: going back never touches your files, and nothing backs them up either.

`nova update` never moves to an older release by itself. `nova update --version <tag> --allow-downgrade` does, while that release's packages are still kept.

## When something goes wrong

- **`nova doctor`** looks the system over and says how to fix what it finds (Settings → Software Update → Check for problems). `sudo nova doctor` also checks the boot menu's entries.
- **A bug report**: Settings → Software Update → Bug report → **Save**, or `nova doctor --bundle`, writes one `.tar.gz` to Downloads: what `nova doctor` finds, the journal, crashes, versions, devices and the graphics memory each program holds, with names, e-mail and network addresses and serial numbers masked. Read it before you send it.
- **A part of the desktop stops working**: the menu's Update → Restart a Service, or `nova restart shell|audio|wifi|bluetooth`.
- **The disk is too full**: an update stops before it changes anything when `/` has less than 4 GiB free. `snapper list` and `sudo snapper delete <number>` remove old snapshots; `sudo pacman -Sc` old downloads, but not while an update is unfinished: it would delete the downloads that update goes on from, with no network too.
- **The boot entries are incomplete after an update**: `sudo limine-update` writes them again.
- **A driver this computer needs is missing** (the 32-bit graphics drivers once Steam is in, game controllers' rules), or NVIDIA's is in where it cannot run: Settings → Software Update offers **Repair**, which needs no new release. `nova update` makes it too, and so does every update.
- **An update cut short** (the power went, pacman stopped partway, or Ctrl+C): the badge says it did not finish. Update again before you restart: the next update clears pacman's stale lock, installs again what the stopped one had put in, so that pacman finishes setting it up (the kernel's boot images among it), the package it was unpacking among them, and goes on to the end.
  - **No network?** After a cut in the middle of a kernel's update, the kernel that starts has lost its modules, the network's among them. Update anyway: once the stopped update had downloaded its packages, the next one finishes from those and the package lists it read, without GitHub. One that stopped before that needs the network, and leaves the update unfinished as it was.
  - A computer that does not start after a power cut mid-update starts from the snapshot taken before it ([going back](#going-back)): the update names its number.
- **A service of Nova's fails**: a notification names it once, a few seconds after it fails (or at login, for one that failed as the computer started), and again if it fails anew after it was started again, by you or as it is used (dictation, at each use). One that systemd starts again by itself after each failure is named once it has been started again three times without staying up five minutes in between, and not again until it has. Check for problems says more. Each update has it look twice more, after the snapshot taken before and after the one taken after, for an error putting them in the boot menu.
- **The install stopped**: see [installing Nova](install.md#when-the-install-stops).
- **A fault of this one computer** (a bad memory cell, a device that needs a quirk) is fixed with a [patch](patches.md), which a reinstall keeps.

Apps are installed, updated and removed in the [App Center](apps.md).
