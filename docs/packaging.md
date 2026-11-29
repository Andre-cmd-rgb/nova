# Packaging

This page covers the packages Nova builds, why each is Nova's to build, and how each is kept up to date.

Every package Nova publishes has its PKGBUILD under `packaging/`.

- CI builds them (`.github/workflows/release.yml`) against the Arch Linux Archive snapshot a release pins.
- Nothing is built on a laptop, except to test a PKGBUILD.

| Package | Built from | Why Nova builds it |
|---|---|---|
| `nova` | this repository, `make install` | everything Nova is |
| `nova-keyring` | `packaging/nova-keyring` | the key the `[nova]` repository is signed with, small enough for the installer ISO |
| `linux-nova`, `linux-nova-headers` | Arch's `linux` packaging plus BORE | the kernel Nova boots on x86-64-v3 CPUs |
| `nvidia-open-nova` | Arch's `nvidia-open` packaging | NVIDIA's open modules prebuilt for `linux-nova`, so no DKMS on the laptop |
| `limine-entry-tool`, `limine-snapper-sync` | the AUR recipes, pinned; one patch to the entry tool | the boot-entry and snapshot-menu tools, which are AUR-only; every kernel's UKIs built side by side, two at a time |
| `whisper-cpp` | `packaging/whisper-cpp`, its release tag | dictation's speech engine, with its own copy of ggml: Arch's links Arch's ggml, which breaks it as it moves on |
| `cmatrix` | Arch's `cmatrix` packaging, from upstream's current commit | 2.0, the last release, fills a resized window with solid blocks; upstream fixed that in 2020 and has made no release since |
| `quickshell` | Arch's `quickshell` packaging, with Nova as its distributor and no debug package | the shell runs on it, and it uses Qt's private API: it must be built against the Qt it runs with, and Arch's lags a Qt update by days |
| `hyprland` | Arch's `hyprland` packaging, plus eleven patches | `xwayland:scale`: X11 apps the same size on every display, which Hyprland does not have yet; X11 games fullscreen at the resolution they set, with a mouse that turns their view; release binds that fire when the modifier is let go first, which dictation's Super+D needs; and a window group's tabs without 160 MiB of textures at 4K, no unused depth buffer on Intel's iris (48 MiB a 4K monitor), and fullscreen windows drawn with alpha sent straight to the display at a scale above 1, and back with no black frames; and a frame without effects drawn straight into the display's buffer, without the copy from a work buffer; and a closing window that fades out with its contents, border and blur together |

The kernels a system boots:

- `linux-nova` on a CPU with the x86-64-v3 instructions, with `nvidia-open-nova` for an NVIDIA card.
- Arch's own `linux` in its place on an older CPU, with `nvidia-open`.
- `linux-lts`, always, as the fallback entry, with `nvidia-open-lts` when there is an NVIDIA card.

## What `nova` depends on

- Each of `nova`'s dependencies in `packaging/nova/PKGBUILD` says, in a comment, what of Nova's needs it, unless its name says so.
- A package Nova stops needing goes into `src/cli/retired`, with what took its place: `nova update` removes it where Nova alone wanted it (installed as a dependency, needed by nothing else), never one installed by name. udiskie went that way when `nova-sessiond` took over mounting drives.
- A system service Nova stops shipping is stopped by the `nova` package's `pre_upgrade` (`packaging/nova/nova.install`), while its program and its unit are still there: its own stop is often what puts the computer back (a radio handed back to the network, patterns taken out of a controller), and once its files are gone, the reload pacman makes leaves a running unit without its stop. Its enablement links and what it kept go there too, a person's files removed as that person (`setpriv`). `tests/unit/tools/package-scriptlet.bats` runs it on a stand-in for `/`.
- Nova's Rust uses libsystemd (D-Bus, the journal) through `nova-sd`, linked as `libsystemd.so.0`: `systemd` is a dependency already.
- Nova's cursor theme is drawn as the package is built (`theme/cursor/build`, from `make install`): `librsvg`, `xorg-xcursorgen` and `hyprcursor` are in `makedepends` for it, and CI installs them too, so the theme's tests run there rather than skip.
- `check()` runs `cargo test` and `make test`. `nova-sessiond`'s tests start a private `dbus-daemon` and write journal files with `systemd-journal-remote`; both come with `dbus` and `systemd`, which every Arch build root has.

## Building one locally

To check a PKGBUILD change, build in a container or a spare machine, never on a machine whose state matters:

```sh
cd packaging/<name> && makepkg --syncdeps --cleanbuild
```

- `nova` builds the committed `HEAD` of this checkout, not uncommitted changes.
- `NOVA_SOURCE='git+https://…#tag=v…'` builds a tag instead.
- CI's containers are prepared by `tools/ci-setup` and build through `tools/build-package`.

## linux-nova

The PKGBUILD is Arch's `linux` with these changes, and its header comment says which Arch packaging commit it follows:

- the BORE scheduler patch, pinned to a commit and a checksum;
- `nova-config.sh`, the complete list of config differences from Arch's `config.x86_64` (the BORE scheduler, `HZ_1000`, …). It runs `apply` before `make olddefconfig` and `check` after, so a Kconfig change that drops one of them fails the build;
- `KCFLAGS=-march=x86-64-v3`;
- the `pkgbase` `linux-nova`, and no documentation package.

### Updating the kernel

1. Take the new version's `PKGBUILD` and `config.x86_64` from Arch's packaging (`https://gitlab.archlinux.org/archlinux/packaging/packages/linux`) and carry over the changes above. Note the new packaging commit in the header.
2. Check that the pinned BORE patch still applies. BORE names its patches after the first kernel of a series (`linux7.2-rc1`), so a point release keeps the same patch, and a new series needs the matching one, pinned to a commit.
3. Update `b2sums` (`updpkgsums`) and build. `nova-config.sh check` fails the build if a delta did not survive.
4. Name the new Arch patch (and a new BORE patch) in `NOTICE`, which names every patch a PKGBUILD applies by its file name: `tests/unit/tools/notice.bats` fails until it does.

A changed `packaging/linux-nova` means the next release rebuilds the kernel instead of reusing the cached one.

## nvidia-open-nova

**Its `pkgver` joins two versions**, NVIDIA's and the `linux-nova` build the modules are for: `615.78.08_7.2.11.arch1_1`.

- NVIDIA's must equal `extra/nvidia-utils` in the release's Arch snapshot, because userspace and modules have to match exactly.
- The release workflow writes both from the snapshot and the kernel it built, so a new driver in Arch, or a new kernel, needs nothing by hand.
- The committed value is only the last one released.

## limine-entry-tool and limine-snapper-sync

**Rebuilt from their AUR recipes, with the source pinned to a commit**, not a tag (tags can move).

- `limine-entry-tool` follows the AUR's `limine-mkinitcpio-hook`, the entry tool with its mkinitcpio half: `limine-update`, the pacman hook that rebuilds the UKIs and boot entries whenever a kernel changes (and in every update of `nova`, whose `nova-blacklist` initramfs hook is one of the files it watches), and the `sd-btrfs-overlayfs` initramfs hook a snapshot boots with.
- **`parallel-uki.patch`** builds every kernel's UKI and fallback side by side, two at a time, each kernel's fallback first, then installs them one after another as before. `limine-mkinitcpio-install` built them one after another, and mkinitcpio spends most of a build on one processor in a folder of its own. The messages (each on the stream it was written to), the order of the entry tool's calls and a failed kernel's skip are the same, whichever build ends first (a build's status is kept under its image); an image started for another kernel, or with another command line than the one read at its turn, is built again, two at a time still. It runs in every kernel update and in the installer's boot-loader step.
  - **Two at a time**, because a build's folder in `/tmp`, which is RAM (on Arch, and in the installer's `arch-chroot`), holds about its image for most of the build and some three times it in its last second, and `/tmp`'s peak is where those seconds meet. Measured on the ThinkPad P1 with the real mkinitcpio, sealed, this machine's two kernels, on AC in the performance profile (two at a time the median of five to seven runs; in a slower power state, Nova's layout took 40.9, 29.6 and 29.2 s, with the same peaks):

    | Layout | One at a time | All at once | Two at a time |
    |---|---|---|---|
    | Nova's: linux-nova with a fallback, linux-lts | 14.9 s, 789,092 KiB | 10.3 s, 789,492 KiB | 10.6 s, 789,504 KiB |
    | portable (`nova usb`): no autodetect, so every image a fallback's size | 15.2 s, 390,076 KiB | 5.4 s, 545,712 KiB | 10.2 s, 390,620 KiB |
    | `MKINITCPIO_FALLBACK=yes`: a fallback for each kernel | 24.6 s, 1,021,644 KiB | 11.0 s, 1,250,360 to 1,322,656 KiB | 13.3 s, 1,022,376 KiB, up to 1,093,552 when the two fallbacks end together |

  - **An interrupted run** (Ctrl+C, a TERM, a hang-up, a closed pipe) stops every build and waits for it before the script's folder goes, as one built at a time did: each build is mkinitcpio itself, at the head of a process group of its own, as a background job ignores Ctrl+C, and it is sent one TERM, as mkinitcpio removes its folder in its EXIT trap, which a second would cut short. A build does not hold the boot partition's lock, which it does not need, so one left running by a death no trap sees (a KILL) does not keep the next run off the boot partition.
  - **mkinitcpio's post hooks** run as each build ends, given that build's kernel, initramfs and UKI, so two builds' hooks may run at once, and an image no kernel takes has them too. sbctl's signs the UKI it is given in place and reads its database without writing it (`sbctl sign`, no `--save`), which two can do at once; a post hook that wrote one file for every build would need a lock of its own. Nova ships none, and an install needs Secure Boot off.
- Their gradle builds download dependencies, so they need network access at build time.

To update: take the new AUR PKGBUILD, compare it with ours, pin the commit behind the new tag, and update the checksums. Then:

1. Put the new commit's `install/arch-linux/limine-mkinitcpio-hook/usr/share/libalpm/scripts/limine-mkinitcpio-install`, as it is, in `tests/unit/packaging/fixtures/limine-entry-tool-<commit>/`, and remove the old commit's folder. `tests/unit/packaging/limine-entry-tool.bats` finds it by the PKGBUILD's `_commit`, applies the patch to it as `prepare()` does, and holds the patched script against it with stand-ins for mkinitcpio, the entry tool and pacman: the same output on each stream, the same images and calls in the same order, in each case it names, and an interrupted run that stops as upstream's does. Its copies of the script have their system paths rewritten to the test's folders, and it refuses one where a path is left, so a new path in upstream's script needs a line in the test's `script()`.
2. Apply `parallel-uki.patch` to the new script (`patch -Np1 -d limine-entry-tool -i …/parallel-uki.patch`); where it does not apply, write it again from two copies of the file, its description at the top, and set the date on the patched script's `Modified by Nova` line, which GPL-3.0 asks for. It wraps `build_uki` (the build moved to `start_uki`), and adds `prebuild_ukis` before `main()`'s loop over the kernels, which must make the same checks as `process_kernel`, the traps that stop the builds, and the last `wait`.
3. Run the test, and read what upstream changed in the script: a new step between the builds and their install, or a new file the builds share, is one the test may not know of.

## cmatrix

**Arch's recipe, built from upstream's current commit** (`5c082c6`, 2023-12-09, 56 commits after 2.0), with nothing of Nova's in it.

- **Why Nova's own:** 2.0 never sets a cell's head-of-stream flag. After a resize, the grid is allocated again, and cells the old memory leaves marked as heads draw `addch(-1)`: a character with every attribute on, reverse video among them. A resized window fills with solid blocks, in any terminal, see-through or not.
- Upstream fixed that in December 2020 (`7ab2d95` and `6d62080`, issue #98), and has since made the terminal's own background show through (`use_default_colors`). It has made no release since 2019, so Arch's package still has the bug.
- **Its files are Arch's:** upstream's build drops console fonts into `/usr/share/consolefonts` when the builder has that folder; the recipe puts them where Arch's package does instead.

To retire: once Arch ships a cmatrix with those commits, delete `packaging/cmatrix` and its line in `release.yml`.

## whisper-cpp

**Built from the release tag with the copy of ggml the tag carries**, with its CPU and Vulkan backends, and no ffmpeg, as dictation hands the engine its samples, never a file. `nova-dictationd` opens its `libparakeet.so.1`; `parakeet-cli` stays in the package for measuring against (`-ng` keeps it off the GPU).

- **Why Nova's own:** Arch's `extra/whisper-cpp` links Arch's own `ggml`, which is updated apart from it. ggml 0.29 (2026-11-08) stops whisper.cpp 1.9.5 as it loads the model, rebuilt or not, so the `[nova]` build is the one installed, `[nova]` being first in `pacman.conf`.
- **Every CPU generation:** Nova also runs on CPUs older than x86-64-v3, so ggml's CPU backend is built for every generation (`GGML_CPU_ALL_VARIANTS`) and the best the CPU has is loaded as it starts: `zen4` (AVX-512 with BF16) on a Ryzen 7040 or newer, `icelake` on the P1's Tiger Lake. Those are shared libraries, kept in `/usr/lib/whisper-cpp` and found there by `RUNPATH`, apart from Arch's ggml. `nova-dictationd` loads them from that folder alone (`ggml_backend_load_all_from_path`), as ggml's own `ggml_backend_load_all` would also try every `libggml-*.so` in the current folder, a service's home. `check()` fails when the build has no `x64`, `haswell`, `icelake`, `zen4` or Vulkan backend, so that a ggml that renamed one cannot leave a computer on a slower one unnoticed.
- **The integrated GPU hears:** ggml's Vulkan backend (`GGML_VULKAN`) is one more of those libraries, and `nova-dictationd` hears on the computer's integrated GPU where ggml's Vulkan drives one, never on a discrete GPU, which a laptop would wake for it: its unit hides NVIDIA's Vulkan driver, and of the cards ggml lists only an integrated one is taken (`src/dictation/src/engine.rs`). With none, or one that will not start, the CPU hears. Measured on the ThinkPad P1 Gen 4i's Tiger Lake-H GPU, the smallest Xe (32 EU), against its 8 cores with AVX-512, the same words each time:

  | | GPU | CPU |
  |---|---|---|
  | one hearing of 11 s of speech, its encoder | 0.58 s | 1.05 s |
  | one hearing of 66 s (`parakeet-cli`, the whole run) | 4.2 s, 1.7 CPU seconds | 8.0 s, 62 CPU seconds |
  | an 11 s dictation through the daemon, its words after the key is let go | 0.8 to 1.0 s | 2.1 to 3.0 s |
  | the daemon's every hearing of a 66 s dictation, back to back (`--hear`) | 33 s, 11 CPU seconds | 70 s, 400 CPU seconds |
  | the model's load | 0.24 to 0.38 s | 0.12 to 0.13 s |

  A stand-in compositor drawing two full-screen textures at 1920x1200, 60 times a second, on the same GPU missed no frame while it heard: its worst frame took 6.8 ms (2.3 at rest, 11.6 with the CPU hearing instead). The first load after a Mesa update compiles the shaders the model uses, 1.6 s, which Mesa's cache keeps. The cost is the library, 46 MB of the package's 67 installed.

- **One release at a time:** `nova-dictationd` declares libparakeet's functions and structs as that release's `include/parakeet.h` does, and passes two of them by value. The soname is the major version only (`.so.1` for every 1.x) while `parakeet_full_params` changes between minor releases, so the daemon asks `parakeet_version()` as it opens the library and treats any release but `VERSION` in `src/dictation/src/engine.rs` as no engine (Settings and `nova dictation status` say so, the journal says which). A test ties `VERSION` to this `pkgver`.

To update: bump `pkgver` to a newer tag, then the checksum (`makepkg -g`); check every declaration in `src/dictation/src/engine.rs` against the new `include/parakeet.h`, and only then move its `VERSION` to the same tag (the test fails until both agree). Arch's version no longer matters.

## hyprland

**Arch's Hyprland with eleven patches.**

- **`xwayland-scale.patch`** adds the option `xwayland:scale`: X11 windows drawn at one scale on every display, 1:1 on a display of that scale and shrunk on one of a lower scale. `nova-hyprland-x11-scale` sets it to the largest display's scale, rounded up ([hardware](hardware.md#a-sharp-display)).
- **`release-bind.patch`** makes a release bind fire when its modifier is let go before its key. Without it, a dictation held on Super+D and ended by letting go of Super first keeps recording until the next press.
- **`xwayland-emulated-modes.patch`** fullscreens an X11 game at the resolution it set through RandR, its exclusive fullscreen mode. XWayland gives a game no real mode: it tells the game the display has the mode, scales a window of that size up to the display, and names the mode in the window's `_XWAYLAND_RANDR_EMU_MONITOR_RECTS` for the window manager to size it by, as GNOME and KDE do. Hyprland did not read it and gave the window the whole display, so the game drew every pixel of it whatever its setting: Minecraft at 1280x720 drew 4800x3000 on the ThinkPad P1's panel (`xwayland:scale` 2), 15.6 times the pixels, each one rendered, copied from the NVIDIA card to the Intel one and shrunk. Measured in a nested Hyprland at the P1's panel and scale on the Intel GPU, an SDL3 game drawing a flat picture made 14 to 18 times the frames with it. A game's in-game mouse is then as fast as at that resolution: XWayland scales the mouse's motion by the mode, as it does on GNOME and KDE.
- **`xwayland-relative-motion.patch`** keeps an X11 game's mouse turning its view. XWayland posts a pointer motion that comes without a relative one (a window placed under the pointer, a warp) on an absolute device of its own, and the X server then switches its core pointer to that device's axes. SDL before 3.4.16 reads those axes once, at the first raw motion: a game whose window opened under a still pointer then takes each motion of the mouse for a position, and its view twitches and comes back. Minecraft 26.3 ships SDL 3.4.14 and would not turn. Hyprland now sends XWayland a zero relative motion with each such motion, so every motion stays on XWayland's relative device. With Minecraft's SDL, a windowed game's grab got -2390 pixels for 300 of mouse motion before, and 300 with it.
- **`groupbar-gradient-column.patch`** draws the tabs of a window group from gradient textures one pixel wide. Hyprland rendered each of the four (`col.active`, `col.inactive` and the two locked ones) at the size of the monitor and kept them from every config load on, group or no group: 160 MiB of graphics memory at 3840x2400 for a vertical gradient that is the same in every column. Nova turns the gradients on (`data/hypr/look.lua`, the tabs filled with the theme's colours). In a nested Hyprland at the P1's panel, the compositor held 375 MiB at rest instead of 608, and a picture of a group is the same, pixel for pixel.
- **`stencil-without-depth.patch`** gives each monitor's stencil texture, which blur's `ignore_alpha` pass draws through, no depth buffer beside it. Hyprland made it `GL_DEPTH24_STENCIL8` and turned depth testing off. Mesa's iris keeps depth apart from stencil, so the depth part alone was 48 MiB a monitor at 3840x2400: in a nested Hyprland at the P1's panel, 321 MiB at rest instead of 375, and pictures with blur and `ignore_alpha` on every layer are the same. The texture is `GL_STENCIL_INDEX8`, with nearest filters, only where that was measured: a GLES 3.2 context whose EGL driver (`EGL_MESA_query_driver`) is `iris`, decided once and logged (`Framebuffer stencil: …`). A driver may refuse a stencil-only texture, and Hyprland aborts on a framebuffer that is not complete; so if one is not, the patch attaches the stock texture instead, logs a warning, and keeps the stock one from then on. Every other driver, zink over Intel's Vulkan driver among them, keeps the stock texture.
- **`opaque-region-surface-size.patch`** lets a fullscreen window at a scale above 1 go straight to the display. Hyprland sends a fullscreen window's buffer to the display controller as it is (direct scanout, which the ThinkPad P1's module turns on) only if the window is opaque, and it counted a window opaque when its pixel format had no alpha or when its opaque region reached the size of its buffer. The region is in the surface's own coordinates and the buffer's size is in pixels, so at the P1's scale of 1.6 a window drawn with alpha that declares itself wholly opaque, as Chrome and mpv do, was not (`hyprctl monitors`: `solitaryBlockedBy` `OPAQUE`), and every frame of a fullscreen video was composited into a new 3840x2400 one: Chrome playing YouTube fullscreen kept the render engine 61% busy in Hyprland alone. The region is now held against the surface's size and must cover all of it. Chrome at a text size other than the default still draws a pixel or two more than the panel, which direct scanout does not take ([fact 58](hardware/thinkpad-p1-gen4i.md#hard-won-facts)).
- **`scanout-format.patch`** keeps the format Hyprland draws in while a fullscreen window goes to the display in another. Chrome draws in ABGR8888 and the P1's display is XRGB8888; to send Chrome's buffer to the display, Hyprland took its format for the monitor's own, which is also its swapchain's, so each time a video went to the display and came back the swapchain was made again twice (three new 3840x2400 buffers each time). The first frame after it went to a new buffer never drawn into, and one of the three new ones got only what had changed, its turn every third frame: on closing a fullscreen video or switching workspace away from it, the wallpaper and the gaps around the windows flashed black until the whole screen changed. Now only the commits that show the window's buffer carry its format; the render resources keep the monitor's, and so does the swapchain on the display of the card Hyprland draws with, where the frames after a scanout go to buffers that already hold one. A second card's display (the P1's HDMI port is the NVIDIA card's) shows a copy aquamarine makes in the swapchain's format, so there the swapchain still follows the scanout, and is made again in the monitor's format before the next frame is drawn, as Hyprland's own fix after 0.57.2 (98b642e1) does.
- **`draw-straight.patch`** draws a frame that needs no effect straight into the display's buffer. Hyprland draws every frame into a work buffer and copies the damaged part of it to the display's buffer: what blur, a screen shader, zoom, colour conversion, a turned monitor, a mirror or a screen capture read back. A frame with none of them, which is most of them on Nova (no blur but behind terminals), had the copy for nothing: with a 4K video playing in a window on the P1, 6.4 ms of Hyprland's GPU time per frame with it, 4.0 ms without. Only surfaces, textures, rectangles, borders, shadows and glows may be in such a frame, with the background's clear among them, and a thin band along the edges of opaque windows is cleared first, so every pixel that changes is written as in the work buffer. `render:draw_straight = false` turns it off.
- **`close-snapshot-before-unmap.patch`** keeps a closing window's contents in its close. A window closes as a picture of its last frame, shrinking and fading (`data/hypr/look.lua`), and Hyprland took that picture in the handler of the commit that unmaps the window. A client that unmaps by committing no buffer, as foot does however it is closed (Super+W, `exit`, a signal), had given up its image by then, so the picture held the border alone: the terminal's contents vanished on the first frame, and an empty border shrank, around a blur box for a see-through one. The surface now signals before a commit of no buffer takes its image away, and the window takes its picture then. It is the part of Hyprland's own cdf50901, on main after 0.57.2, that does this, without the window transactions it comes with there.
- **`fadeout-blur-like-window.patch`** draws a closing window's blur as the window had it while open. A tiled window shows the blur Hyprland precomputes of what is under every window (`decoration:blur:new_optimizations`); its close blurred whatever was under it, the neighbour growing into its place among it, which showed smeared through the closing window. And it drew that blur as strong as the square root of the window's fade, an opening window's as strong as the fade itself: at a quarter of the fade, half a blur, so the blur outlasted the contents and border it sat under. Both are now the open window's, and the blur's corners are the window's own at a scale above 1 (8 pixels where the window's are 12 at 1.6, before). In a nested Hyprland at 1.6, recorded frame by frame from the labwc it runs in, the border, the blur and the contents of a closing terminal (alone, beside another, floating, opaque) stay one box in every frame, and fade together.

- **Why Nova's own:** one X server serves every display, so an X11 app draws at one scale, and Hyprland shows it at each display's own resolution: drawn for a 2x panel, it is twice its size on a 1x monitor. The ten of Nova's own are offered to Hyprland (`packaging/hyprland/UPSTREAM.md`), and the eleventh, `close-snapshot-before-unmap.patch`, is Hyprland's already; once a Hyprland release has them all, this package goes and Arch's comes back.
- **The PKGBUILD is Arch's**, at the packaging commit its header names, with the patches applied in `prepare()`, `hyprland` alone (Arch's `hyprpm` works with it), and no debug package.
- **Its pkgrel is Arch's, a dot, and Nova's revision of the patches:** `0.57.2-1.8`. pacman takes a package from the first repository that has it, and `[nova]` is first, so it is the one installed. Newer than Arch's build of the same pkgrel (`vercmp 0.57.2-1.8 0.57.2-1` is 1), it replaces Arch's on a system that had it as an ordinary update; going back to a release without it, `nova update`'s downgrade (`-Suu`) puts Arch's back.
- **The release workflow** writes Arch's pkgrel from the snapshot (Arch raises it when a library Hyprland links changes its soname, and the build must link the snapshot's), and builds it once per snapshot, 45 CPU-minutes, some 15 to 20 on a hosted runner, beside the other builds. It builds it only while the snapshot's Hyprland is the `pkgver` here: a newer Hyprland in Arch is released as Arch's, unpatched, with a warning on the run, and X11 apps go back to the rule for Arch's Hyprland until the patches are moved onto it.

To move the patches onto a new Hyprland:

1. Take Arch's new `PKGBUILD` (`https://gitlab.archlinux.org/archlinux/packaging/packages/hyprland`) and carry over the three changes above; note its packaging commit in the header. Set `pkgrel=1.1`: the `1` is replaced by Arch's in CI.
2. Unpack the new release's source tarball twice, apply the patches to one copy in the PKGBUILD's order (`patch -Np1 -d hyprland-source -i …/xwayland-scale.patch`, then `release-bind.patch`, `xwayland-emulated-modes.patch`, `xwayland-relative-motion.patch`, `groupbar-gradient-column.patch`, `stencil-without-depth.patch`, `opaque-region-surface-size.patch`, `scanout-format.patch`, `draw-straight.patch`, `close-snapshot-before-unmap.patch` and `fadeout-blur-like-window.patch`), and fix what does not apply. A Hyprland that has cdf50901 needs no `close-snapshot-before-unmap.patch`: drop it, and keep `tools/close-check` passing. `fadeout-blur-like-window.patch` changes `CWindowFadeout::create()` (the blur's kind, as `IHyprRenderer::shouldUseNewBlurOptimizations()` decides it for the open window) and `CWindowFadeout::effects()` (its strength and corners) in `src/desktop/state/WindowFadeout.cpp`. `close-snapshot-before-unmap.patch` adds the surface's `preUnmap` signal (`src/protocols/core/Compositor.{cpp,hpp}`) and `CWindow::captureCloseSnapshots()` (`src/desktop/view/window/Window.{cpp,hpp}`). `draw-straight.patch` adds `canDrawStraight()` and `drawStraight()` beside `CHyprOpenGLImpl::end()` (`src/render/OpenGL.{cpp,hpp}`), calls them in `CHyprGLRenderer::endRender()` (`src/render/GLRenderer.cpp`), adds `CRenderPass::drawsOnly()` (`src/render/pass/Pass.{cpp,hpp}`) and the option (`ConfigValues.cpp`); a new kind of pass element is drawn through the work buffer until `drawsOnly()` lists it. `scanout-format.patch` changes `CMonitor::attemptDirectScanout()`, `handleDSleave()`, `resources()` and `CMonitorState::ensureBufferPresent()` (`src/output/Monitor.cpp`), and `COutputCommitCoordinator::failed()` (`src/output/OutputCommitCoordinator.cpp`): every place that set `m_drmFormat` for a scanout. `opaque-region-surface-size.patch` changes `CWindowPresentation::opaque()` (`src/desktop/view/window/WindowPresentation.cpp`). `stencil-without-depth.patch` changes the stencil texture's format and attachment in `CGLFramebuffer::internalAlloc()`, with the driver check above it (`src/render/gl/GLFramebuffer.cpp`); the PKGBUILD's `check()` looks for its fallback's warning in the binary. `groupbar-gradient-column.patch` changes the texture's size in `renderGradient()` (`src/render/decorations/CHyprGroupBarDecoration.cpp`). `xwayland-emulated-modes.patch` reads the property in the XWM (`src/xwayland/XWM.cpp`, the atom in `XWayland.hpp`, the modes in `XSurface.hpp`), sizes the window in `CX11Backend::configure()`, and adds `tests/desktop/view/X11EmulatedMode.cpp`. `xwayland-relative-motion.patch` sends the zero relative motion in `CSeatManager::sendPointerMotion()` (`src/managers/SeatManager.cpp`), and knows whether the frame had one in `src/protocols/RelativePointer.{cpp,hpp}`. `release-bind.patch` changes `shadowBinds()` and its two release-path callers (`src/keybinds/Manager.{cpp,hpp}`), and adds a test to hyprtester's `keybinds.cpp`. For `xwayland-scale.patch`, the places it changes are those that read `xwayland:force_zero_scaling`, plus the option's definition (`ConfigValues.cpp`), its refresh (`PropRefresher`) and `MonitorPositionController`'s test. A place the new Hyprland reads `force_zero_scaling` that the patch does not know must ask `xwaylandScale()` too: `grep -rn force_zero_scaling src`.
3. Write each patch again from the two copies: the description at its top, then `diff -u` of each changed file, named `a/…` and `b/…`. Update `sha256sums` (`updpkgsums`).
4. Build it, with `-DWITH_TESTS=ON` once to run `hyprland_gtests` and hyprtester's `keybinds.cpp` tests. Check X11 apps on two displays of different scales in a nested Hyprland: their size on each, the pointer, and menus. Run `tools/xwayland-game-check --hyprland <the new build>`: an X11 game's fullscreen modes, and its mouse in the game and in menus. Check Super+D on release with Super let go first, the tabs of a window group (Super+G), and blur behind a terminal and behind a layer with `ignore_alpha`. Run `tools/scanout-check --hyprland <the new build>`: a fullscreen window drawn with alpha and marked opaque must be solitary at scale 1.6, so that direct scanout may take it, and one in a graphics card's buffer in ABGR8888 must go to direct scanout, leave it and go again. On the P1 itself, close a fullscreen video in Chrome: nothing around the windows may flash black, and `hyprland.log` has no `Swapchain: Reconfigured` as it goes to the display or comes back. Run `tools/straight-check --hyprland <the new build>`: the display's picture must be the same with `render:draw_straight` off and on, frames must be drawn straight while nothing is blurred, and none while a terminal is. Both checks run at the P1's panel by default; `--size 1920x1200 --scale 1.5` runs them at a 13" laptop's, such as the ThinkPad X13 Gen 4's. Run `tools/close-check --hyprland <the new build>`: a closing terminal's contents must be in its close, and its blur must fade with them, not outlast them.

A new patch on the same Hyprland raises Nova's revision instead (`1.8`).

## quickshell

**Arch's recipe, built against the Qt of the release's snapshot**, with nothing of Nova's in it but the distributor's name, and no debug package.

- **Why Nova's own:** Quickshell, which Nova's shell is, uses Qt's private API, which Qt does not keep the same from one release to the next, patch releases too. Started on a Qt it was not built against, it warns that it is likely to crash (`quickshell --private-check-compat` exits 1). Arch rebuilds it after a Qt update, but not with it: Qt 6.12.1 came on 2026-11-25, and four days later Arch's Quickshell was still the build for 6.12.0. A release cut then would have given every system that mismatch. Each release builds its own on its snapshot instead, so the Qt it ships is the one Quickshell was built against.
- **Its pkgrel is Arch's, a dot, the snapshot's Qt and Nova's revision:** `0.3.2-1.601200101` is revision 1 of Arch's `0.3.2-1`, built against Qt 6.12.1. It is newer than Arch's build of the same pkgrel, from the first repository in `pacman.conf`, as with Hyprland above, and a build against another Qt is another version, so `nova update` installs it with that Qt, and a move back to an older release takes the older build with the older Qt. The PKGBUILD holds `1.1`, Arch's pkgrel and the revision; the release workflow writes the rest from the snapshot and builds it once per snapshot, some 10 minutes; while the snapshot's Quickshell is another version than this `pkgver`, the release has Arch's, with a warning on the run.
- **CI's check** runs the shell's tests on today's Arch, and builds this package there too when Arch's fails `--private-check-compat`, kept until the packages it links change.

To move to a new Quickshell: take Arch's new `PKGBUILD` (`https://gitlab.archlinux.org/archlinux/packaging/packages/quickshell`), carry over the changes its header lists, note its packaging commit there, set `pkgrel=1.1` and the new checksum, and run the shell's tests (`tests/qml/run`, `tools/qml-smoke`). Once Arch rebuilds Quickshell with every Qt update it ships, this package can go.

## nova-keyring

Holds `nova.gpg`, `nova-trusted` and `nova-revoked`, written by `tools/keyring-export`. Its `pkgver` is the date the key set last changed.

Making and replacing the key is in [releasing.md](releasing.md#the-signing-key-once).
