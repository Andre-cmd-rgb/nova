# Performance

This page covers how Nova keeps the desktop responsive while something heavy runs (a build, a video encode, a big copy), what was measured to choose each setting, which of CachyOS's tunings Nova takes and which it leaves, and what the compositor holds in graphics memory and spends on see-through windows.

The aim: a compile may take a few seconds longer, but the pointer, the windows and typing must not wait for it.

## What was wrong

On the ThinkPad P1 (Gen 4i, 8 cores, 16 threads), a day of builds left this in the journal and the pressure files:

- Hyprland's cgroup had waited about 50 s in total for a CPU (`cpu.pressure`), and libinput logged stalls of 2.5 to 4 s.
- Memory and I/O pressure were close to nothing.

So the lag was the desktop waiting for a CPU. systemd gives the compositor's slice (`session.slice`: Hyprland, the shell, Xwayland, PipeWire, the portals) and the apps' slice (`app.slice`) the same weight, 100. The apps' processes share one group, so a build's compilers stood in line with the browser's and the terminal's threads as equals.

## What Nova sets

- **The desktop's slice weighs 1000, the apps' 100** (`data/systemd/user/session.slice.d/10-nova.conf`).
  - When both want a CPU, the compositor gets it first. It uses a few percent, so the apps still get nearly all of the machine.
  - The compositor's median lateness under a build fell from 0.58 ms to 0.06 ms, its worst frame from 4.8 ms to 2.9 ms.
- **Known batch jobs step back** (`nova-sessiond`'s `batch-jobs` duty, `src/session/daemon/src/batch.rs`).
  - The list is short: the build drivers `make`, `gmake`, `ninja`, `samu` and `makepkg` with the processes they have started directly, then `rustc`, `cc1`, `cc1plus`, `clang`, the linkers (`ld`, `ld.lld`, `mold` and the rest) and `ffmpeg`. `cargo` itself does not step back, so what `cargo run` starts is not demoted. Each `rustc` it runs steps back as it is found, and so do the linkers and C compilers under it, by their own names.
  - Each gets nice 10, `SCHED_BATCH` and the idle I/O class, every thread.
  - What a driver starts later inherits that and keeps it, whatever it is. The app `make run` starts runs stepped back, and so does `sudo pacman` under `makepkg -si`.
  - An `ffmpeg` run in a terminal steps back too, once the CPU is contended: a recording as well as an encode.
  - Only the user's processes in `app.slice` step back (an app's, a terminal's). The desktop's own helpers run in `session.slice`, and are left alone: the shell's screen recording and Quick Look's decoders, which are `ffmpeg` too.
  - A thread put ahead on purpose (a negative nice, a real-time policy) keeps its place.
  - It costs nothing at rest. The duty sleeps on a trigger on `/proc/pressure/cpu`, which wakes it only in a two-second window in which tasks waited for a CPU 10% of the time. Then it reads each process's `/proc/<pid>/stat` once: 18 ms for 2,400 processes on the P1 under load. Its own thread runs as a batch job too.
  - While a build runs it looks every two seconds. When the load is not a build (a game, a VM), a look finds no job, and the duty rests 4 s, then 8 at most, until the pressure drops. The trigger still wakes the duty during a rest, and the rest ends there if tasks have waited for a CPU since the last wake a quarter of the time more than that load made them wait over its last ten seconds: a build started during a game can end it. A load at 75% or more leaves no room to rise, and its rests are slept out. Measured on the P1 under a steady load that is not a build (eight threads at `SCHED_IDLE` on four CPUs), with every look counted as finding no job: in a minute at a CPU pressure of about 40%, 23 looks at every window against 7 with the pace; in a re-check over 30 s at an avg10 of 55 to 80%, 15 against 4. That is 3 to 4 times fewer looks. A look reads every process's `/proc/<pid>/stat` (27 ms for 3,500 processes then), while a wake during a rest reads only `/proc/pressure/cpu`. When the same threads started during a rest from a load at 3 to 9%, it ended 1.3 to 4.8 s after they did, in three runs.
  - The journal hears, at debug priority, the first process of each job that steps back, and how many stepped back once the load is over: two lines for a build. The pressure can drop for two windows in the middle of a build too (a long link, a configure step). The journal then hears the count so far, and the build's next step back starts a new one; nothing steps forward.
  - So a build steps back within about two seconds of filling the CPUs. When it starts during another load that a look found no job in, it can take up to the current rest (at most 8 s) and a window, or less once its pressure rises over that load. A compiler that lives less than that may end before it is found. A driver's are caught through the driver.
  - With the build stepped back from its start, the app in front's 99th percentile under it fell from 8.0 ms to 3.8 ms, and the build's CPU time did not change. That is the duty's best case: the measurement started the build stepped back rather than running the duty.
- **Hyprland's main thread asks for a short time slice** (`packaging/hyprland/short-time-slice.patch`).
  - That thread draws every frame; Hyprland has no render thread of its own. It asks the kernel's scheduler for a slice of 100 µs, the shortest it takes, instead of the default (2 ms on the P1), so that when it wakes for a frame while a build keeps every CPU busy, it is let in sooner. Its share of the CPU stays the same.
  - Any program may ask this for its own threads, with no capability, and it starves nothing: the thread stays a normal one, at its own nice level.
  - The threads and programs Hyprland starts later (Mesa's, what a key binding runs) get the default slice again.
  - In the VM beside a build, with the desktop's slice at 1000, the compositor's 99th percentile fell from 2.05 ms to 1.06 ms and its worst frame from 4.5 ms to 2.6 ms, and the build's CPU time did not change (the table below).
  - `export HYPRLAND_NO_SHORT_SLICE=1` in `~/.config/uwsm/env-hyprland` turns it off from the next login.
- **BBR paces what the computer sends** (`net.ipv4.tcp_congestion_control = bbr` in `90-nova.conf`, the module loaded at boot by `modules-load.d/nova-tcp-bbr.conf`). See the network results below.

Nothing here changes how fast a build runs alone: weights and nice levels count only while two things want the same CPU.

## How it was measured

`tools/latency-check` measures it, and every number on this page comes from it or from the same probe on the P1 itself.

- **The VM:** it boots this computer's own kernel and root file system (read-only, through virtiofs) in a VM. Every setting can be tried as root there without touching the computer it runs on.
- **The load:** a clean `cargo build -j4` of this tree, in a loop, in the apps' group, on 4 CPUs.
- **The probes** (`tools/latency`, `nova-latency probe`): a loop that wakes on a fixed beat, works for a set time and sleeps until the next beat, as a compositor or a game does.
  - **The compositor** (S): in the session's group, a frame every 8.3 ms (120 Hz), 1.5 ms of work each.
  - **The app in front** (F): in the apps' group beside the build, a frame every 16.7 ms (60 Hz), 4 ms of work each.
  - A frame's lateness is the time from its beat to the end of its work, beyond the work itself: 0 means the CPU was there at once. A frame done after the next beat is a missed frame.
- **Rounds:** each configuration runs once a round, round after round, so the laptop's own load falls on all of them alike. The tables give the median over three rounds.
- **The noise:** the laptop was busy with other builds during these runs, and the VM's CPUs waited for the laptop's. At rest the VM's compositor probe had a 99th percentile between 0.17 and 4.1 ms from round to round, so only large differences in the VM tables count.
- **"Batch"** in the tables starts the whole build stepped back with `SCHED_BATCH`, as the duty leaves it once it has found it: in the VM 10 nice levels behind the probes (`nice -n 10 chrt -b 0`), as the duty puts it (nice 10 against 0); on the P1 9 levels behind, one less than the duty. It is the duty's best case: the time before the duty acts (about two seconds, and up to the current rest, at most 8 s, when the build starts during other load) and short compilers it misses are not in it.

The P1 runs (first table) used the same probes and build in systemd slices of their own (`systemd-run --user --scope` in an `nbench.slice`, its session part's weight set with `systemctl --user set-property --runtime`), pinned to CPUs 4 to 7, without touching the session's slices. They ran through the shared heavy-job queue, so the probes and the build all started at nice 10 and "batch" was nice 19. The configurations ran in a fixed order each round while the laptop's other load fell (a load average from 23 to 8). The script is not in the tree; it is these commands around the probe and `cargo build -j4`.

To run the VM experiments again (heavy, alone):

```sh
tools/latency-check --rounds 3 --secs 20 cpu base s1000 batch s1000+batch
```

`tools/latency-check --help` lists every experiment and configuration.

## Results

### The desktop under a build (the P1, real slices)

| | Compositor: median / p99 / worst | App in front: p99 / worst | Missed frames in 3 runs (compositor, app) | Build's CPU in 20 s |
|---|---|---|---|---|
| Before | 0.58 / 3.1 / 4.8 ms | 8.0 / 11.4 ms | 15, 17 | 65 s |
| Desktop's slice at 1000 | 0.06 / 2.0 / 2.9 ms | 7.9 / 11.9 ms | 0, 2 | 67 s |
| Batch (best case) | 0.48 / 3.3 / 6.9 ms | 3.8 / 4.6 ms | 4, 0 | 67 s |
| **Both (what Nova ships; batch as its best case)** | **0.16 / 2.1 / 3.2 ms** | **3.5 / 5.4 ms** | **0, 0** | **67 s** |
| The focused app at weight 300, alone | 0.51 / 3.3 / 5.9 ms | 4.2 / 5.3 ms | 2, 0 | 67 s |
| Both (batch as its best case), and the focused app at 300 | 0.14 / 2.1 / 3.1 ms | 4.2 / 6.3 ms | 0, 0 | 69 s |

A run has 2,400 compositor frames and 1,200 of the app's. The 15 and 17 missed before were all in one run. Before, a build stole up to 11 ms from the app in front; with both settings, about 5.

**The focus boost was built and left out.** It gave the focused app's unit a CPU weight of 300 through systemd, which also makes every app a CPU group of its own. Alone it helped the app in front nearly as much as the batch step back. On top of the two settings above it added nothing. It would also raise a build whenever its terminal has the focus.

### Schedulers (VM, nothing else changed)

| Scheduler | Compositor p99 | App in front p99 | Build's CPU in 20 s |
|---|---|---|---|
| BORE (Nova's kernel) | 3.0 ms | 8.4 ms | 58 s |
| EEVDF (BORE off) | 3.6 ms | 8.9 ms | 57 s |
| sched_ext `scx_lavd` | 4.0 ms | 9.0 ms | 55 s |
| sched_ext `scx_bpfland` | 1.9 ms | 3.3 ms | 51 s |
| BORE with Nova's two settings (batch as its best case) | 2.2 ms | 3.7 ms | 58 s |
| The compositor at `SCHED_RR` | 0.11 ms | 7.2 ms | 56 s |

### The compositor's time slice (VM, the desktop's slice at 1000)

| Compositor's thread | Compositor: median / p99 / p99.9 / worst | App in front: p99 | Build's CPU in 20 s |
|---|---|---|---|
| The default slice (before) | 0.04 / 2.05 / 2.54 / 4.5 ms | 7.5 ms | 60.1 s |
| 500 µs | 0.09 / 1.08 / 2.11 / 3.5 ms | 7.4 ms | 59.6 s |
| **100 µs (what Nova ships)** | **0.07 / 1.06 / 1.68 / 2.6 ms** | **7.4 ms** | **60.6 s** |
| `SCHED_RR` | 0.02 / 0.13 / 0.83 / 1.1 ms | 7.0 ms | 59.4 s |

The median of five rounds (`tools/latency-check --rounds 5 cpu s1000 s1000+slice500 s1000+slice100 s1000+rt`), each 2,400 compositor frames. A shorter slice halves the 99th percentile and costs the build nothing; its median frame waits a few hundredths of a millisecond longer, far inside a frame. The two slices differ in the tail: at 500 µs two of the five rounds had frames 8.7 and 21.5 ms late, and missed 2 and 10 of them; at 100 µs no frame was over 3.3 ms, and none missed. A second run, in the opposite order, agreed in the two rounds the laptop's other load left alone (99th percentile 2.08 and 2.15 ms before, 1.62 and 1.50 ms at 500 µs, 1.11 and 1.12 ms at 100 µs); that load disturbed its other three (up to hundreds of missed frames, the build at as little as half its CPU), which are left out.

### Memory: MGLRU's `min_ttl_ms` (VM, 4 GB, zram)

A program held 3 or 4 GB and asked for 256 MB more every two seconds, beside the build.

- With the kernel's default (0), it never ended. The machine thrashed: 18 to 34% of the time fully stalled on memory, and the compositor's worst frame was 21 to 89 ms.
- At 1000 (CachyOS's value), the kernel's OOM killer ended the program in 3 of 6 runs, and the desktop stayed smooth (worst frame 6 to 10 ms). In the other 3 it thrashed as before.

### Disk (VM: a 2 GB write beside small saves with `fdatasync` every 20 ms)

| Scheduler | The write | A save, p99 | A 4 KiB read, p99 |
|---|---|---|---|
| none (Arch's default for NVMe) | 2,032 MB/s | 133 ms | 0.9 ms |
| mq-deadline, the write at idle priority | 2,440 MB/s | 129 ms | 0.9 ms |
| BFQ | 227 MB/s | 33 ms | 0.8 ms |
| BFQ, the desktop's I/O weight at 1000 | 249 MB/s | 134 ms | 2.1 ms |
| none with blk-iocost, the desktop's weight at 1000 | 190 MB/s | 18 ms | 1.5 ms |

### Network (VM: an upload through a 50 Mbit/s link, 25 ms each way, a 1000-packet queue)

| | Upload | A ping beside it |
|---|---|---|
| CUBIC (the kernel's default) | 48.9 Mbit/s | 318 ms |
| BBR | 46.3 Mbit/s | 52 ms |
| CUBIC, 1% of packets lost | 3.8 Mbit/s | 50 ms |
| BBR, 1% of packets lost | 48.7 Mbit/s | 51 ms |

### Hyprland's graphics memory (the P1's Intel GPU)

What the kernel counts for Hyprland on the render node (`/proc/<pid>/fdinfo`, `drm-total-system0`) is mostly other programs' memory: every buffer it shows, a window's or the shell's, is imported, and counted there as well as in the program that made it.

- On the P1 (2026-12-06, read only, one 2560x1440 display at 100 Hz, six windows): 405.8 MiB in all, of which 265.1 MiB shared with its clients. Hyprland's own is the rest, 140.8 MiB.
- In a nested Hyprland at 3840x2400 and scale 2: 21 MiB at the start. The shell's wallpaper on the background layer brought it to 308 MiB, 200 MiB of it the wallpaper's buffers, shared. Two windows that draw in shared memory (foot) added 172 MiB of Hyprland's own, about five times their size each; at 2560x1440 and scale 1, 56 MiB, about four times.
- Nothing there is Nova's to cut: Hyprland's logo and splash are off already (`data/hypr/behavior.lua`), and the group bar's and the stencil's patches took 208 MiB off at 4K before (`packaging/hyprland/PKGBUILD`).

## Window opacity

Every window but browsers, video apps, games and a few others was a little see-through while focused (0.985), as well as while not (0.96). A see-through window hides nothing from Hyprland: in each frame it redraws, it draws the wallpaper and every window under that window again, and blends the window over them. An opaque one lets it skip what it covers. So focused windows are opaque now, and unfocused ones keep 0.96 (`data/hypr/rules.lua`).

- **Terminals keep 0.985 while focused too.** Their blur stands in for what is under them, and Hyprland skips that already (`precomputed-blur-opaque.patch`), so their opacity costs next to nothing.
- **A fullscreen window was never affected.** A rule of two values leaves a fullscreen window at 1, so direct scanout took it either way.
- **The look:** in pictures of the same windows, the focused window's pixels differ by 0.75 of 255 levels on average, 4 at most; unfocused windows are the same.

Measured in a nested Hyprland on the P1's Intel GPU, with Nova's look and the wallpaper on the shell's background layer: a focused window over half the screen that redraws every frame (foot scrolling, under the rule other windows get), beside a still one. The GPU's render time in each second of it, the median of five rounds of 10 s, each round at both opacities:

| | Focused at 0.985 (before) | Focused opaque | Hyprland's CPU, before → after |
|---|---|---|---|
| 2560x1440, scale 1 | 169 ms | 122 ms (−28%) | 117 → 115 ms |
| 3840x2400, scale 2 | 405 ms | 300 ms (−26%) | 304 → 273 ms |

Opaque was lower in every round at both sizes.

## CachyOS: what Nova takes and what it leaves

| CachyOS | Nova | Why |
|---|---|---|
| The BORE scheduler | **Kept** (in `linux-nova` already) | No worse than plain EEVDF in the numbers above; the differences are within the VM's noise. |
| sched_ext `scx_lavd` | **Left out** | No better than BORE here, and the build lost 6%. |
| sched_ext `scx_bpfland` | **Left out, for now** | The best scheduler alone, but the build lost 12%, and it needs a root daemon loading a BPF scheduler at boot. Nova's two settings come close with no loss to the build. The kernel has sched_ext, so it can be tried later. |
| ananicy-cpp with its rules for thousands of programs | **Replaced** by the `batch-jobs` duty | Seventeen names instead of thousands, looked at only while something waits for a CPU, and nothing at rest. |
| BBRv3 | **Taken, as mainline BBR** | BBRv3 is a patch outside the kernel. Mainline BBR gave the numbers above. A download's pace is the server's, so only uploads change. |
| MGLRU `min_ttl_ms=1000` | **Left out** | It works through the kernel's OOM killer, which Nova moved away from: systemd-oomd ends a whole app instead (`data/systemd/oomd.conf.d/10-nova.conf`), after Hyprland once took a SIGBUS from a client the kernel killed. And it ended the thrash in only half the runs. |
| I/O schedulers (BFQ, ADIOS) and I/O weights | **Left out** | On NVMe the CPU, not the disk, is what makes the desktop wait. BFQ and blk-iocost cut a big write to a tenth for a shorter tail on saves. The user manager does not delegate the `io` controller either, so weights would need a system drop-in too. |
| A clang, ThinLTO and AutoFDO kernel | **Left out** | Not measured: one kernel build takes an hour of the heavy slot. CachyOS reports a few percent of throughput, while the lag here is a matter of scheduling. AutoFDO needs a profile per CPU family, and `nvidia-open-nova` would have to be built with the same clang. |
| x86-64-v3 packages | **The kernel only** (`-march=x86-64-v3`, already) | Rebuilding Arch's packages for v3 is a distribution's worth of work for a few percent in some programs, and nothing for lateness. |
| `-O3`, LTO and x86-64-v3 for the compositor | **Left as it is** | Hyprland builds at `-O3` already (its `CMakeLists.txt` adds it to every build but Debug) and turns LTO off itself, as it may break plugins, which Nova supports. Built for v3, Hyprland and Quickshell would not start on the older CPUs Nova installs on ([hardware](hardware.md#what-every-computer-needs)). |

## Background services

What the session's helpers and the system's daemons cost at rest, read on the P1 on 2026-12-06 four hours after login (PSS from `/proc/<pid>/smaps_rollup`, the median of three readings; `ps` RSS for the system's daemons, whose PSS a user cannot read):

| Service | Cost | What Nova does |
| :--- | :--- | :--- |
| The speaker tuning's own PipeWire (`nova-speaker-tuning.service`) | 7.8 MB PSS | Kept for now. Hosting the graph inside WirePlumber instead (its `LocalModule`, as WirePlumber's own `software-dsp.lua` does) would save most of it and keep the live switch, but it has to be heard on the P1 first. |
| LocalSearch, the index Files searches | 20.6 MB PSS, once Files has started it | Indexes on AC only (`index-on-battery=false`, `data/mime/90_nova.gschema.override`). It still indexes the whole home folder. `throttle` does nothing in LocalSearch 3.12. |
| at-spi, the accessibility bus (four processes) | 2.6 MB PSS | Kept: apps start it as they ask for the accessibility bus, and one started without it would need a restart to be read aloud. |
| The mobile data widget's `gdbus monitor` | 0.7 MB PSS | Kept: with no SIM the modem is parked, and the widget listens so that a SIM put in brings it back. |
| ModemManager | 17.8 MB RSS | Kept: it reads the modem's SIM slot. |
| CUPS | 10.2 MB RSS | Started by the first program that asks for printers, and kept running: Arch's `cupsd.conf` already sets `IdleExitTimeout 60`, but CUPS never exits on idle while its web interface (`WebInterface Yes`) is on. |
| Avahi | 6.5 MB RSS | Kept running from boot: it gives the computer its `.local` name on the network. |

## Dictation

Measured on the P1 on 12-06, sealed from the session; each number is a median.

- **The paste** (`nova-dictationd --paste`, `src/dictation/src/paste.rs`) is Rust, and asks Hyprland on its socket. It was a Bash script that started seven programs (itself, wl-copy, hyprctl and jq for the window's tags, hyprctl for each key, a `sleep` between them), and wl-copy started a dozen more, through xdg-mime, to guess the words' type: 20 programs and 26 forks in all. Now wl-copy is told the words are text and is the one program started (with its own `cat`, which hands the words over): 3 programs and 3 forks. Against a stand-in Hyprland on a headless sway, 20 pastes each: the paste key went down 21 to 27 ms after the start (two runs), and now 2.6 ms. The requests are hyprctl's, byte for byte, and the clipboard offers the same kinds as before.
  - The 50 ms between the press and the release stays: the words are pasted as the keys go down, so it costs no wait, and SUPER + V holds its keys as long (`data/hypr/keys/clipboard.lua`).
- **The model is still unloaded once the words are out** (`IDLE` in `src/dictation/src/main.rs`). It loads in 0.25 to 0.35 s (0.3 to 0.5 s in the session's journal) while the microphone starts and the first words are said, so it is ready before the let-go. With JFK's 11-second sample as the microphone, the words came this long after the let-go (5 dictations each):

  | Held | Loaded at the start | Kept from the dictation before |
  | :--- | ---: | ---: |
  | 0.5 s | 183 ms | 280 ms |
  | 1 s | 281 ms | 245 ms |
  | 2 s | 283 ms | 266 ms |
  | 4 s | 275 ms | 270 ms |

  Kept, the model held 750 to 850 MB of graphics memory (the computer's own memory, on an integrated GPU) and 60 to 90 MB besides, and the words came no sooner: the differences go both ways, and at most 36 ms in its favour.
- **The pill's wave keeps its `Behavior on height`.** Its 18 bars take a new height about 290 times a second (not the 1,080 an audit counted), and with the Behavior or without, the frames were the same: 62 a second, the median 16.0 ms and the 99th percentile 17.4 ms apart. The shell's main thread spent about 2 ms of CPU a second less without it (5.0 against 6.9 ms, three runs each, which varied by 4 ms among themselves). Without it the bars step a whole pixel at a time and jump with each loudness reading, every 45 ms.

## What could go further

- **The compositor at real-time priority** cut its 99th percentile from 3.0 ms to 0.11 ms in the VM, and to 0.13 ms against the short slice's 1.06 ms (the time slice table). KWin does this, as `SCHED_RR` with the capability it is given. Hyprland has no such code: it would be a patch to Nova's Hyprland package plus `setcap cap_sys_nice` on its binary, a capability Hyprland would have to drop again before it loads plugins and its Lua config, and a compositor that spins at `SCHED_RR` holds a CPU. rtkit cannot do it safely, because it needs an `RLIMIT_RTTIME` that kills a compositor busy for longer. The short slice takes half the lateness with none of that.
- **The shell's heavy helpers run with the desktop's weight.** The screen recording's `ffmpeg` (its encode and finishing pass) and Quick Look's decoders are started by the shell or Hyprland, so they run in `session.slice` with its weight of 1000, and the batch duty leaves them alone there. They should be started in `app.slice` or `background.slice` instead (`systemd-run --user --slice=…`).
- **The duty itself in the VM.** The "batch" rows above are its best case. Running `nova-sessiond`'s `batch::run` in the guest would measure the time before it acts.
