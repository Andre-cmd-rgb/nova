# Releasing Nova

A release is a git tag (`v1.0.0-beta.1`), built by CI into a GitHub release and a folder of Nova's package bucket. Nothing is built or published from a laptop.

This page covers what a release contains, versions, the signing key and the package bucket (each set up once), the release twice a month with its hardware checklist, withdrawing a broken release, removing old ones, and the upgrade test.

## What a release contains

A release lives in two places. The GitHub release holds its notes, `nova-usb`, and `release.toml`, which `nova update` and `nova-usb` look for there:

| On the GitHub release | What reads it |
|---|---|
| `nova-usb` | people: makes the installer stick from the ISO, or a portable Nova |
| the ISO's `.sha256` | people who write the ISO to a stick themselves |
| `release.toml` and its `.sig` | `nova update` and the installer: the version, the Arch Linux Archive date the release was built and tested against, and the address of its `[nova]` repository |

Everything else is in the `nova-packages` bucket on Cloudflare R2, in a folder named after the tag, served at `https://nova-packages.piserver.stream/<tag>`:

| In the bucket | What reads it |
|---|---|
| `nova.db`, `nova.files` and their `.sig` | pacman: the signed `[nova]` repository |
| `*.pkg.tar.zst` and their `.sig` | pacman: `nova`, `nova-keyring`, `nova-wallpapers`, `linux-nova`, `linux-nova-headers`, `nvidia-open-nova`, `limine-entry-tool`, `limine-snapper-sync`, `cmatrix`, `whisper-cpp`, `hyprland`, `qt6-svg`, `quickshell` |
| `nova-<version>-x86_64.iso`, its `.sha256`, and the `.sha256`'s `.sig` | people, and `nova-usb`: the installer, with every package an install can need, and the checksum it checks the ISO with |
| `nova-usb.sig` | people: the release notes link it |
| `release.toml` and its `.sig` | a copy |

- **Every system stays on its release.** `release.toml` points pacman at the release's folder, and every system stays on its release's packages and Arch snapshot until `nova update` moves it to the next one.
- **The bucket keeps the newest releases alone.** Once a release is published, the folders of the releases before it go, ISOs and all, but for the newest final release's and v1.0.0's, which stays for good ([below](#removing-old-releases)). A system on an older release has its packages installed already, and `nova update` needs only the newest folder to move it on.
- **The bucket can move.** Since each release names its own folder, the bucket can move to another host at any release: `tools/release-pin --packages`. It is served from the host's top, with no folder before the releases': `tools/packages-prune` takes the bucket's top folders for releases and removes any other.
- **Packages first, then the release.** The publish job puts the files in the bucket first, trying an upload the bucket turns down three times in all, and reads each back from the public address (`tools/packages-upload`), so a release never appears on GitHub before its packages can be downloaded.
- **The ISO carries every package.** `tools/build-iso` puts every package any install can need on it, as the `[nova-offline]` repository in `nova/repo` (`tools/offline-repo`), so every stick installs without internet, a stick of an older release too. That makes it 3.7 GB (1.0.0-rc.17's is 3,681,273,856 bytes), more than GitHub takes a release file (2 GiB): it is in the bucket, beside the packages it carries.
- **File names:** `tools/repo-build` stops on a package file name a URL or the stick's FAT would change (an epoch's `:`, a development build's `+`).

## Versions

Tags are `vMAJOR.MINOR.PATCH`, with an optional `-beta.N` or `-rc.N`.

- **The pkgver:** the `nova` package turns the tag into its pkgver. `v1.0.0-beta.1` becomes `1.0.0beta.1`, which pacman sorts before `1.0.0` (`vercmp 1.0.0beta.1 1.0.0` is -1), so moving from a beta to the final release is an ordinary upgrade.
- **Pre-releases:** a tag with a `-` becomes a GitHub pre-release, which reaches testers and nobody else ([below](#a-release-twice-a-month)).

After a final release:

- **The next is a patch version**: v1.0.0, then v1.0.1, the fortnight's fixes and Arch's updates.
- **New features make a minor version** (v1.1.0), and a major one is for what breaks how Nova is used: Actions → candidate → Run with *minor* or *major*, or `gh workflow run candidate.yml -f version=minor`.
- **A version once started** is continued by every candidate after it, the scheduled ones too, until it is final. A patch candidate still open when a minor one starts is left behind, never promoted.

## The signing key (once)

**Everything a system installs or reads is signed with one key.**

- The `[nova]` repository and every package in it are signed, and pacman refuses anything else (`SigLevel = Required` in `installer/pacman.conf`).
- The files read without pacman are signed with the same key: `nova update` refuses a `release.toml` without a good `.sig`, and `nova-usb` checks `release.toml` and the ISO's `.sha256` before it downloads the ISO.
- The public key ships in the `nova-keyring` package, and `tools/inline-ui` writes it into the `nova-usb` on the release page, which runs on systems without it.
- The private key lives only in the `NOVA_REPO_KEY` repository secret and in an offline backup.

### Making it

1. Make a key used for nothing else. It has no passphrase, because CI signs unattended, so it never lives on a laptop's normal keyring:

   ```sh
   export GNUPGHOME=$(mktemp -d)
   gpg --quick-gen-key 'Nova repository <nova@users.noreply.github.com>' ed25519 sign 3y
   gpg --list-secret-keys --with-colons | awk -F: '$1 == "fpr" { print $10; exit }'
   ```

2. Write `packaging/nova-keyring` from it, and commit the three files:

   ```sh
   tools/keyring-export <fingerprint>
   ```

3. Store the private key as the secret, and keep one offline copy (an encrypted USB stick, not the cloud):

   ```sh
   gpg --armor --export-secret-keys <fingerprint> | gh secret set NOVA_REPO_KEY
   gpg --armor --export-secret-keys <fingerprint> > /media/backup/nova-repo-key.asc
   rm -rf "$GNUPGHOME"
   ```

The release workflow checks that the secret's key is the one in `nova-keyring/nova-trusted`, so a mismatch fails before anything is signed.

Nothing that runs next to the key can change under a moved tag: each action is pinned to a commit (Dependabot proposes newer ones) and each container image to its digest (`archlinux:base-devel@sha256:…`). `tools/pin-images` moves every image to the one its tag names today, and `tools/pin-images --check` says whether a tag has moved since; `tests/unit/tools/workflows.bats` fails a workflow with an image or action that is not pinned.

Nor can a value a step reads run as code there: GitHub writes an expression (`${{ … }}`) into a step's script before bash reads it, so a step takes an input or another job's output through `env:`, as a variable's value. `tests/unit/tools/workflows.bats` fails a script with an expression in it that reads more than its job's matrix, whose values are the workflow's own.

### Replacing the key

**Replacing the key (expiry, or a leak) takes a transition release.** pacman checks every signature before any package's install script runs, so a system has to trust the new key before it sees anything signed with it.

**CI says when.** The key is made to last three years. From 180 days before it expires, CI's check job fails (`tools/keyring-check`, at every push and every candidate) until `nova-keyring` holds a trusted key with longer to go, which step 1 puts there. Once the key has expired, pacman refuses everything it signed.

1. Make the new key. Append its public key to `nova.gpg` and its `FINGERPRINT:4:` line to `nova-trusted`, and release, still signing with the **old** key. Systems that update now trust both.
2. In a later release, run `tools/keyring-export <new> <old>`, which trusts only the new key and lists the old one in `nova-revoked`, put the new key in `NOVA_REPO_KEY`, and release.

- **A system that skipped the transition release** fails to verify the next update. Installing the transition release's `nova-keyring`, which the old key signed, fixes it: `sudo pacman -U <its URL on the transition release>`, then `nova update`.
- **After a leak**, revoke at once instead and say so in the release notes, since a leaked key must not stay trusted for a transition.

### Flathub's key

The App Center adds Flathub from `src/apps/data/flathub.flatpakrepo`, which carries Flathub's public key, and CI fetches Flathub's catalog with it. That key expires on 2027-06-14. From 182 days before its last day (2026-12-14), `tools/flathub-key-check` warns: in CI's check job at every push and every candidate, and in `recipes.yml` every day (`daily.yml`) and before each candidate and release. Once the key has expired, flatpak can no longer check what Flathub signs, so `recipes.yml` fails: the daily run fails, which GitHub mails, and a candidate or a release stops there, as its fetch of Flathub's catalog would. CI's check job only warns, as no push can fix it. Then replace the file with the one Flathub publishes, `https://dl.flathub.org/repo/flathub.flatpakrepo`, once its key lasts longer, and run `tests/unit/apps/flathub-repo.bats`, which checks its address and its key's fingerprint. Move the dates `tests/unit/tools/flathub-key-check.bats` pins (the key's last day, the day its warning starts and the day before) and the two above to the new key's: that test fails until they are.

## The package bucket (once)

The packages are public and signed, so the bucket only has to serve them; it holds nothing secret.

1. In the Cloudflare dashboard, turn on R2 and create the bucket `nova-packages`, storage class Standard (the free tier covers only that).
2. In the bucket's settings, connect a custom domain from the same Cloudflare account (`nova-packages.piserver.stream`). Leave the `r2.dev` address off: it is rate-limited and not meant for real downloads. A different address means changing the default in `tools/release-pin`.
3. Create an Account API token for R2: Object Read & Write, on `nova-packages` only. Store its two halves as repository secrets, and the account ID (on the R2 overview page) as a repository variable:

   ```sh
   gh secret set R2_ACCESS_KEY_ID
   gh secret set R2_SECRET_ACCESS_KEY
   gh variable set R2_ACCOUNT_ID --body <account id>
   ```

A release takes about 4 GB of the bucket, 3.7 GB of it the ISO and 0.35 GB its packages, and the bucket keeps the newest release, the newest final one and v1.0.0 ([below](#removing-old-releases)): 12 GB at most between releases, and 16 GB for the hours a release is being made, since its folder is uploaded before the one before it goes. Storage past R2's free 10 GB costs $0.015 per GB a month, averaged over the month, so about 3 cents a month; downloads are free.

## A release twice a month

Nova follows Arch two weeks behind, tested: each release is a candidate first.

### 1. Candidate

On the 1st and the 15th, `candidate.yml` runs CI on `main`, and checks the App Center's recipes on yesterday's snapshot (`recipes.yml`), that the snapshot's `qt6-svg` is the very build Nova's is made from (`qt6-svg.yml`), and that its Hyprland is not a later build of Arch's whose recipe changed (its `hyprland` job, `tools/hyprland-check`), so a miss stops it before a tag and hours of building. Then it tags the commit it tested as the next candidate (`tools/release-next`: `v1.0.0-rc.1` with no release yet, then the next `-rc.N`, and after a final release the next patch version's `-rc.1`), and calls `release.yml`, which:

1. pins yesterday's Arch Linux Archive snapshot, as the candidate started, the one its recipes and `qt6-svg` were checked on (`tools/release-pin --verify`), and checks that a `packaging/linux-nova` changed since the release before comes with a new version (`tools/kernel-version-check new`): two builds under one version would share the kernel's folder ([Packaging](packaging.md#the-kernels-name));
2. reuses the `linux-nova` build cached by the hash of `packaging/linux-nova`, or builds it against the snapshot (`kernel.yml`, about two hours), but never a version the release before shipped (`tools/kernel-version-check unbuilt`): a lost cache needs a raised `pkgrel`. `kernel.yml` also builds it as soon as a change to `packaging/linux-nova` reaches `main`, so a release finds it ready. It compiles through ccache, whose cache it keeps beside the build, so a point release compiles again only the files it changes (cold, two hours; the same kernel again from the cache, 27 minutes). It keeps a new one only when more than one file in a hundred was compiled anew, and `daily.yml` drops all but the newest: each is 3.6 GB of the 10 GB GitHub keeps for the repository. Every third day it reads both caches, since GitHub drops one nothing has read for a week;
3. builds the other packages on the same snapshot, in six jobs side by side (`nova` with the three it depends on, `whisper-cpp`, `hyprland` while the snapshot's Hyprland is the build Nova's patches are made for, or a rebuild of it (`tools/hyprland-check`; another version releases Arch's, with a warning, and a later build of Arch's whose recipe changed fails the release, below), `qt6-svg` while the snapshot's `qt6-svg` is the very build Nova's is made from (`tools/qt6-svg-check`; another fails the release, below), `quickshell` against the snapshot's Qt, and `nvidia-open-nova` at the snapshot's driver version), and meanwhile fetches Arch's packages for the ISO and the upgrade test, once for both (`tools/arch-packages`), and checks the App Center's recipes against the snapshot, which its systems install apps from (`recipes.yml`, `tools/apps-recipes-check`). This one stops the release; CI's run on today's Arch only warns, and `daily.yml` checks yesterday's snapshot every day and opens an issue on a miss, closed by itself once every one is decided;
4. signs them into the repository (`tools/repo-build`), which has Nova's `qt6-svg` unless the run asked for Arch's (`arch_qt6_svg`): a build gone missing stops it there;
5. builds the ISO (`tools/build-iso`), with every package an install can need on it, and signs `release.toml`, the ISO's `.sha256` and `nova-usb` with the repository key;
6. installs from it in a KVM virtual machine with no questions asked, boots the result and checks it from inside (`tests/install/run`), four times: onto a plain disk and an encrypted one on virtio, onto a plain one on NVMe, and onto a plain one on virtio again with a processor without x86-64-v3 (`--cpu Westmere`, QEMU's nearest model to x86-64-v2-AES), where the installer puts Arch's own kernel in place of `linux-nova`, whose pacman hook refuses it there; the serial logs are kept as the run's `install-logs`, with the session's journal when a check fails. Beside it, `upgrade-test` installs the release before this one and moves it forward and back ([below](#the-upgrade-test));
7. publishes it all as a pre-release, which only testers are offered: systems with Settings → Software Update → Test release candidates on (`nova update --candidates on`), and those installed from a candidate until a final release newer than theirs is out; then removes the releases before it from the bucket.

The release's notes say what changed (`tools/release-notes`): the commits since the release before it whose subjects are a `feat`, a `fix` or a `perf`, each under its part of Nova, and a link to every commit. A commit of another kind that takes something out of Nova, or changes how it is used, has a `!` after its type (`refactor(part)!: …`) and is listed too, as removed or changed. A candidate is compared with the tag before it, a final release with the final one before it. So a commit's subject is written for the person reading the notes: what Nova now does, not what the code was changed to.

A final release's notes sum those weeks up for the people who never saw its candidates: what is new, better (`perf`) and fixed, each sorted by part, a sentence said twice said once, and without the parts that are not the system people run (the site, its pictures, the tools, the tests, the release itself). Before them goes the introduction written for that version, where there is one: `docs/release-notes/<version>.md` (`1.0.0.md` for v1.0.0), plain Markdown with no heading of its own, as `main` has it when the release is built. So it can be written once the candidate is tested, before the promote, or changed on the published release afterwards (`gh release edit <tag> --notes-file …`). The first final release has none before it to compare it with: its notes are its introduction.

Before each candidate, bring Nova Ad Block's filter lists up to date: `tools/adblock-lists` downloads them, checks that Chrome's rules made from them fit its limit and moves the extension's version on, and `tools/adblock-check` runs the result in this computer's Chrome, sealed off, against known ads and the lists' own hiding rules. Commit the lists, the version and `version-sum` together (`chore(adblock): the filter lists of <date>`). `candidate.yml` will not tag a candidate whose lists were last modified more than 21 days ago (`tools/adblock-lists --check`), or whose extension changed since the last tag without a newer version (`--check-version`); both run first, in seconds.

Cutting one at another time, and when a run fails:

- **Nothing is built twice:** every build but `nova`'s own is kept under its snapshot and the files it is made from, so a run started again, and a promote, take the packages as they were built.
- **Actions → candidate → Run** cuts one at any other time. The first one needs the [signing key](#the-signing-key-once) and takes a few hours more, for the kernel.
- **A run that fails on something passing** (a flaky download, say) can have its failed jobs re-run.
- **One that fails on a bug** is cancelled, its tag deleted (`git push origin :refs/tags/<tag>`), and the next run reuses the number. A tag left behind counts as a release that shipped its kernel: `tools/kernel-version-check` would refuse to build that version again.
- **After a change to `packaging/linux-nova` lands, its own `kernel.yml` run (about two hours) finishes green before a candidate is cut**, by hand or on the 1st and the 15th. A candidate started meanwhile builds the same version beside it; the cache keeps one of the two builds, the candidate ships the other, and its promote would ship the one the cache kept.
- **One that stops because the snapshot's `qt6-svg` is not the build `packaging/qt6-svg` is made from** (the candidate's `qt6-svg` job, before its tag; or a release's, after it, for a release run by hand on another snapshot) says both versions; `vercmp` tells which is the newer. Three ways on:
  - **The folder is ahead of the snapshot** (moved onto a build of Arch's that yesterday's snapshot does not have yet): it needs a later `arch_date`. Cut it again once yesterday's snapshot has that build, a day or so on; a release run by hand can be given one (`arch_date`).
  - **The folder is behind** (Arch has a later build): a run already past its tag is cancelled and the tag deleted, as above; then move the folder onto Arch's build ([Packaging](packaging.md#qt6-svg)), and cut it again.
  - **It cannot wait:** cut it with Arch's `qt6-svg`, without Nova's patch, whose SVG pictures read the files they name again: Actions → candidate → Run with `arch_qt6_svg` (`gh workflow run candidate.yml -f arch_qt6_svg=true`), or, for a run already past its tag, Actions → release → Run with the tag, `publish` if it is a candidate, and `arch_qt6_svg`. Its promote has Arch's too, as it reads from the candidate's repository.
- **One that stops because the snapshot's Hyprland is a later build of Arch's whose recipe changed** (the candidate's `hyprland` job, before its tag; or a release's `hyprland` job, after it) names the files of Arch's packaging that changed. Move `packaging/hyprland` onto that build ([Packaging](packaging.md#hyprland), step 1: Arch's changes to its PKGBUILD carried over, its pkgrel's first part Arch's), a change to the PKGBUILD alone, and cut it again; a run already past its tag is cancelled and the tag deleted first, as above. There is no switch to release Arch's Hyprland in its place, as `arch_qt6_svg` is for `qt6-svg`: the move is the way on, and takes minutes. A new Hyprland version in Arch does not stop either: the release ships Arch's, with a warning, until the patches are moved onto it.
- **Once a release is published its files are never replaced:** a re-run only sets its flags again, and a draft alone gets the re-run's files.

### 2. Test

CI has already installed and booted it in a virtual machine. What is left is the hardware: the ThinkPad P1 Gen 4i, the machine Nova is tuned for.

1. On it, following pre-releases, run `nova update` and reboot.
2. Work through the [hardware checklist](#the-hardware-checklist).
3. Now and then, install the ISO on a spare disk too.
4. Read what changed in Chrome's AUR recipe since the commit in `data/browser/aur-google-chrome`, which an install's unattended build holds the recipe to:

   ```sh
   git clone https://aur.archlinux.org/google-chrome.git /tmp/google-chrome
   git -C /tmp/google-chrome diff -p --summary --text --no-textconv --no-ext-diff --no-renames "$(grep -xE '[0-9a-f]{40}' data/browser/aur-google-chrome)" HEAD -- . ':!.SRCINFO' | cat -v
   ```

   `--text` and the rest, as Nova's own review: a recipe's `.gitattributes`, or a NUL in a file, would otherwise show a change as "Binary files differ", or through a converter of your git's settings. `--summary` names a file made executable, or added empty, which has no line of its own; `--no-renames` shows a renamed file whole; `cat -v` writes out the escapes and other control characters a terminal would act on (`^[`, `M-bM-^@M-.` for a right-to-left override).

   Where it still downloads Google's `.deb` at a pinned checksum and its install script does no more than print, put the newest commit in that file on `main`, for the next candidate.

A candidate that fails is not promoted: fix `main`, and the next candidate replaces it.

### 3. Approve

Actions → promote → Run, from the candidate's tag (Use workflow from: Tags) and with it as the input, or:

```sh
gh workflow run promote.yml --ref <tag> -f candidate=<tag>
```

- It tags the same commit with the final version (`v1.1.0-rc.2` becomes `v1.1.0`), builds it again on the candidate's own Arch snapshot, and publishes it as the latest release. Systems pick it up at their next update check.
- It has Arch's `qt6-svg`, without Nova's patch, only where the candidate had it (cut with `arch_qt6_svg`): it reads that from the candidate's `[nova]` repository, so no one has to say so.
- Only `nova` is really built again, for its version: the other packages are the candidate's own builds, which GitHub keeps for a week after they were last read (after that, they are built again too, from the same sources). The kernel's are kept longer: `kernel.yml` reads them every three days.
- A promote that failed after tagging runs again with the same input: it takes the final tag as it is, on the candidate's commit.
- Only the newest published candidate of a version can be promoted: testers on a later one have a later Arch snapshot, which `nova update` never moves back from. Promote names that one before it reads anything from the bucket, which has no folder of an older candidate's once a later one is published.
- It runs from its tag because promote reads `release.yml` from where it runs, and every tool from the candidate's commit; from `main` it refuses once the workflows there have changed.
- A candidate due on the 1st or the 15th waits while promote runs, and after it is the next version's first (`v1.0.1-rc.1`).
- The release's notes start with `docs/release-notes/<version>.md` where `main` has one ([above](#1-candidate)): write it, or look it over, first.

### The hardware checklist

What no virtual machine can check. A line that fails is a bug to fix before approving, or one to write down in the release notes.

- **Boot:** firmware logo to the lock screen with no console text in between; `systemd-analyze` no slower than the last release; a key in the first second shows the boot menu with snapshots, and the one from before the update starts and offers **Restore now** (leave it: the next restart is back on the update).
- **Unlock:** a wrong password is refused; the right one signs Chrome in with no keyring prompt; after that, the fingerprint unlocks, after suspend too.
- **Sleep:** the lid suspends and the machine wakes to the lock screen; `systemctl hibernate` on AC resumes to the session.
- **Power:** unplugged, the profile goes to the battery's mode (power-saver unless one was chosen) and `nova power gpu status` says off; plugged in, it is the plugged-in mode (performance unless another was chosen there) and the card comes back. *Always Off* in Settings keeps the card off. `nova battery limit` reads back what was set. On battery at idle, `src/power/test/watts.sh 300` is no worse than last time.
- **Graphics:** native resolution and refresh rate; `chrome://gpu` shows hardware video decode; a game runs on the NVIDIA card with `nova power run`.
- **Sound:** speakers (`nova audio tuning status`), the microphone, headphones, a Bluetooth headset; the volume and brightness keys show the OSD.
- **Network:** Wi-Fi, Bluetooth pairing, mobile data where there is a SIM.
- **Desktop:** the keyboard layout, at the lock screen and at the greeter after a logout too; the greeter after a logout stays up, untouched, for a minute; the touchpad and keyboard backlight; Chrome, Nautilus, Text Editor and foot start (VS Code, Claude Code and Codex too, where installed), and a text file opens in Text Editor; a theme change reaches every surface; `nova doctor` finds nothing.
- **Chrome:** on a new user, the first start shows the terms in a small floating window in the middle, then, in the EU, the search engine choice, and nothing more (no welcome, no default-browser question); `chrome://extensions` lists Nova Ad Block, on, at the version of the lists' day (Chrome takes a new one at its next start, or within five hours); a news site shows no ads, nor empty boxes where they were; `chrome://policy` shows Nova's policies with no error.

The kernel moves only when `packaging/linux-nova` is updated ([packaging.md](packaging.md#updating-the-kernel)); everything else follows the snapshot.

Pushing a tag by hand (`git tag -s v1.0.1 -m 'Nova 1.0.1' && git push origin v1.0.1`) builds the same way but leaves a draft, for a fix between candidates.

### Withdrawing a broken release

**Withdrawing a release means fixing forward.** A release that turns out broken is never deleted or replaced, and its files stay in the bucket, because systems may already be on it, and `nova update` never moves a system back to an older Arch snapshot unasked. What takes those systems off it is a newer release with the fix:

1. **Stop offering it:** `gh release edit <tag> --draft=true`. Drafts are in no list `nova update` reads, so no other system moves to it; for a final release, `/releases/latest` falls back to the final one before, and with none before it (v1.0.0) to the list of every release. Note it in the tag's release notes before, so the reason stays with it. The releases before it have no folder in the bucket any more ([below](#removing-old-releases)) unless one is the newest final release or v1.0.0, so `nova-usb`, falling back to the one before, may find no ISO until the fix is out: one more reason to cut the fix at once.
2. **Fix forward:** the fix on `main`, cut as the next candidate at once (Actions → candidate → Run) rather than at the next 1st or 15th. For a final release, promote that candidate as soon as it is tested, or tag a fixed version by hand (above) and publish its draft once tested. Systems on the broken release move to it at their next `nova update`.
3. **Until then**, on each system: boot the snapshot from before the update and restore it ([going back](updates.md#going-back-to-before-an-update)).

### Removing old releases

The bucket keeps the newest releases alone, to keep what it costs to the least: once a release is published, `release.yml` removes the folder of every release before it, ISO and all (`tools/packages-prune --older-than <tag> --delete`), but for the newest final release's, which systems that take no candidates are on until the next final one (`--keep`), and v1.0.0's. Folders of releases newer than it, which a build beside it may be filling, stay.

- **v1.0.0 stays for good**, ISO and all: it is Nova's first release, whose ISO its notes and the first announcements link. `tools/packages-prune` keeps it whatever a prune names (`FOREVER` there, about 4 GB).

- **A system on an older release** reads nothing new from its folder: its packages are installed, and `nova update` moves it on with the newest folder alone. Until then, `pacman -Sy` finds no `[nova]` database.
- **A stick of an older release** still installs: its ISO carries every package. The new system's first `nova update` moves it to the newest.
- **Going back a whole release** is to a snapshot: the root snapshot `nova update` takes before it changes anything is on the computer's own disk. `nova update --version <tag> --allow-downgrade` to a release whose folder is gone says so and changes nothing.
- **The upgrade test** installs the release before the one being built, which is the newest published, and so still there. A release run again once a newer one is out finds it gone, and passes that test with a notice.

By hand, for a folder no release removed:

1. **The packages:** Actions → prune → Run, with the releases to keep (`gh workflow run prune.yml -f keep='v1.0.1 v1.0.2-rc.1'`), or a release to keep with every newer one, as `release.yml` prunes (`-f older_than=v1.0.1`); v1.0.0 stays whatever it names. It lists what would go, by folder and size, and removes nothing; with *delete* ticked (`-f delete=true`) it removes it, and reads the bucket again to see that only the kept releases' own files are left (`tools/packages-prune`). It runs there because the bucket's token lives only in the repository's secrets.
2. **The release on GitHub:** `gh release delete <tag> --yes`, and its tag with `git push origin :refs/tags/<tag>`.

- **Keep the newest release's tag.** The next candidate's number comes from the tags there are (`tools/release-next`); with none at all it is `v1.0.0-rc.1`.

**Once, after the first final release.** v1.0.0's own run removes the folders of its candidates from the bucket, as every release removes those before it, but their releases and tags stay on GitHub. Once it is published, take them away by hand, so that v1.0.0 is the first release there is. Only v1.0.0's own candidates go. A newer release stays, with its folder and its tag: a `v1.0.1-rc.1` that the 1st or the 15th cut in the meantime has systems on it, and `tools/release-next` numbers the next candidate after it.

1. **List** what would go, and read it: v1.0.0's candidates alone, and in the prune's log the folders it would remove, none of them v1.0.0's or a newer release's.

   ```sh
   old=$(gh release list --limit 100 --json tagName,isPrerelease \
     --jq '.[] | select(.isPrerelease and (.tagName | startswith("v1.0.0-"))) | .tagName')
   echo "$old"
   gh workflow run prune.yml -f older_than=v1.0.0    # keeps v1.0.0 and every newer release
   ```

2. **Delete** them, once the list is right:

   ```sh
   gh workflow run prune.yml -f older_than=v1.0.0 -f delete=true
   for tag in $old; do gh release delete "$tag" --cleanup-tag --yes; done
   git fetch --prune --prune-tags origin             # and this clone's copies of their tags
   ```

A computer on one of those candidates moves on at its next `nova update`, as from any release whose folder is gone.

### The upgrade test

Before anything is published, CI installs the release before this one and takes it forward and back (`tests/install/run --upgrade`, the `upgrade-test` job), in four starts of one virtual machine:

1. It installs the newest published release older than this one, candidates included, from that release's own ISO and packages, each checked against Nova's key by `nova-usb`'s own code. With none older, it passes with a notice.
2. That system's own `nova update` moves it to this release. After a restart, the version, the pins, the boot entries, the desktop and `nova doctor` are checked, and that the boot menu has the snapshot `nova update` took before it: limine-snapper-sync's entry under Snapshots in `limine.conf`, the one whose command line boots that snapshot.
3. This release's `nova update --allow-downgrade` takes it back, and after a restart the older release is checked again.
4. The snapshot `nova update` took before step 2 replaces the root, as `limine-snapper-restore` does. After a restart, the older version, every one of its packages and its pins are back, byte for byte.

How the guest reaches a release not yet published:

- This release's `[nova]` repository is not published yet, so the guest reads it from the runner, at QEMU's address for the host, over HTTPS with a certificate from a CA made for the run and trusted by that guest alone, and through the `--release-file` option `nova update` already has.
- pacman checks every signature as it always does, and nothing in `nova update` or its root helper changes for the test.

Each start is checked with its own release's probe: the one where this release runs with this release's `tests/install/probe`, the ones where the older release runs with the probe of that release's tag. On the start where this release runs after the upgrade, the probe leaves out the checks of what an install chooses (`fresh_install`: the browser, game controllers' rules), which a computer upgraded from the release before keeps as its own install chose them. This release's probe checks what this release brings, which the older one has not: rc.13's upgrade test failed on rc.12, which had no nova-sessiond and no Printers, before its probe was the tag's.

Choosing the snapshot's entry in the boot menu, its overlay and the notification's **Restore now** are not in it: those are on the hardware checklist. The serial logs are kept as the run's `upgrade-logs`.
