# Performance

This page covers how Nova keeps the desktop responsive while something heavy runs (a build, a video encode, a big copy), what was measured to choose each setting, how long Nova's own sleep hook holds up a sleep and a wake, which of CachyOS's tunings Nova takes and which it leaves, what makes the terminal quicker, what the compositor holds in graphics memory, and what was cut from the boot. It also covers the work the menu and the Calculator do at each key.

The aim: a compile may take a few seconds longer, but the pointer, the windows and typing must not wait for it.

## What was wrong

On the ThinkPad P1 (Gen 4i, 8 cores, 16 threads), a day of builds left this in the journal and the pressure files:

- Hyprland's cgroup had waited about 50 s in total for a CPU (`cpu.pressure`), and libinput logged stalls of 2.5 to 4 s.
- Memory and I/O pressure were close to nothing.

So the lag was the desktop waiting for a CPU. systemd gives the compositor's slice (`session.slice`: Hyprland, the shell, Xwayland, PipeWire, the portals) and the apps' slice (`app.slice`) the same weight, 100, so a build's compilers stood in line with the browser's and the terminal's threads as equals.

### The step back did not protect the apps (found on the P1, 12-06)

The batch duty below first only lowered a build's priority where it ran: nice 10 and `SCHED_BATCH`. A nice level counts only against the tasks of the same CPU group. Each app and each terminal runs in a scope of its own under `app.slice`, and once any unit there has a CPU setting of its own (a `systemd-run -p CPUWeight=…`, a quota, a `systemctl --user set-property`), systemd turns the CPU controller on for every one of them: each scope becomes a CPU group, with the same weight, 100. On Andre's P1 it was on (a scope of the development tools' at weight 1 and a terminal's at 5 were enough). A build in one terminal's scope then shared the CPU with the browser's scope and with the scope of the terminal being typed in as an equal, however nice it was. The step back looked as if it worked (the build's threads were at nice 10) and did nothing for the apps. In the VM below, with each app its own group, the app in front's 99th percentile was 6.5 ms with the build as it was and 7.7 ms with it stepped back where it ran: no better.

Now a build moves out of its terminal's scope into a scope of its own in `background.slice`, whose weight is 30 against the apps' 100 and the desktop's 1000, whichever way the controller is set.

## What Nova sets

- **The desktop's slice weighs 1000, the apps' 100** (`data/systemd/user/session.slice.d/10-nova.conf`).
  - When both want a CPU, the compositor gets it first. It uses a few percent, so the apps still get nearly all of the machine.
  - The compositor's median lateness under a build fell from 0.58 ms to 0.06 ms, its worst frame from 4.8 ms to 2.9 ms.
- **Known batch jobs step back, behind the apps** (`nova-sessiond`'s `batch-jobs` duty, `src/session/daemon/src/batch.rs`).
  - The list is short: the build drivers `make`, `gmake`, `ninja`, `samu` and `makepkg` with the processes they have started directly, then `rustc`, Go's `compile`, `cc1`, `cc1plus`, `clang`, the linkers (`ld`, `ld.lld`, `mold` and the rest), `ffmpeg`, `zstd`, `xz` and `bsdtar`. `cargo` and `go` themselves do not step back, so what `cargo run` or `go run` starts is not demoted. Each `rustc` cargo runs steps back as it is found, and so do the linkers and C compilers under it, by their own names.
  - Each moves out of the app's or the terminal's scope into a scope of its own, `nova-batch-<job>-<pid>.scope`, in `background.slice` (`background-graphical.slice` for the graphical session's apps, which ends with the session as they do). The duty asks the user's own systemd for it on the session bus (`StartTransientUnit` with `Delegate=yes`), and moves the rest of the same job (the same process group) into the same scope (`AttachProcessesToUnit`, which systemd allows only into a delegated scope), at once and at later looks. systemd ends the scope once its processes have.
  - The job's driver (`make`, `ninja`) moves first and alone, as what it starts from then on starts in its scope; then the rest. systemd refuses a whole request if one of its processes has ended since it was found, and a parallel build's compilers end all the time, so the duty asks again with those still there.
  - systemd-oomd may end a moved job as it may an app, with the same limits (`data/systemd/oomd.conf.d/10-nova.conf`): the scope carries the two settings `app.slice` has (`ManagedOOMMemoryPressure=kill`, `ManagedOOMSwap=kill`, `app.slice.d/10-oomd.conf`), so it is judged on its own memory pressure and on the swap. Nothing else in `background.slice` can be ended: it also holds uwsm's lifeline of the session (`wayland-session-bindpid@.service`), whose end is the whole session's.
  - A moved job no longer ends with its app's or terminal's scope. The tray's Quit and a scope's stop leave it running, and `make &` outlives the terminal it was started in; a build in the foreground still ends with the terminal, which hangs up on it.
  - Each also gets nice 10, `SCHED_BATCH` and the idle I/O class, every thread, as before: those order it behind the other tasks of its new group, and the I/O class counts across groups.
  - What a moved job starts later starts in its scope, inherits that priority and keeps it, whatever it is. The app `make run` starts runs behind the apps, and so does `sudo pacman` under `makepkg -si`.
  - An `ffmpeg` run in a terminal steps back too, once the CPU is contended: a recording as well as an encode.
  - Only the user's processes in `app.slice` step back (an app's, a terminal's). The desktop's own helpers run in `session.slice`, and are left alone: the shell's screen recording and Quick Look's decoders, which are `ffmpeg` too (see "What was checked and left as it is").
  - Only a process right in an app's or a terminal's scope moves (`app-*.scope` in `app.slice` or `app-graphical.slice`, as Nova's launcher and uwsm name them), and only from one that keeps systemd's defaults. Elsewhere it steps back where it is: in a scope with a CPU or memory setting of its own (a quota, a weight, `systemd-run --user --scope -p MemoryMax=8G make`), whose limits it keeps; in another scope (`systemd-run`'s), a user service, or a group a scope made inside itself (a container's); and in a Flatpak app's scope, which its sandbox's processes run right in, so that the tray's Quit still ends them and the camera's indicator still names the app. Where the session bus or systemd does not answer, the job steps back where it is, the journal says why once a load, and a later look moves it once they answer.
  - A thread put ahead on purpose (a negative nice, a real-time policy) keeps its place.
  - It costs nothing at rest. The duty sleeps on a trigger on `/proc/pressure/cpu`, which wakes it only in a two-second window in which tasks waited for a CPU 10% of the time. Then it reads each process's `/proc/<pid>/stat` once: 18 ms for 2,400 processes on the P1 under load. Its own thread runs as a batch job too.
  - While a build runs it looks every two seconds. When the load is not a build (a game, a VM), a look finds no job, and the duty rests 4 s, then 8 at most, until the pressure drops. The trigger still wakes the duty during a rest, and the rest ends there if tasks have waited for a CPU since the last wake a quarter of the time more than that load made them wait over its last ten seconds: a build started during a game can end it. A load at 75% or more leaves no room to rise, and its rests are slept out. Measured on the P1 under a steady load that is not a build (eight threads at `SCHED_IDLE` on four CPUs), with every look counted as finding no job: in a minute at a CPU pressure of about 40%, 23 looks at every window against 7 with the pace; in a re-check over 30 s at an avg10 of 55 to 80%, 15 against 4. That is 3 to 4 times fewer looks. A look reads every process's `/proc/<pid>/stat` (27 ms for 3,500 processes then), while a wake during a rest reads only `/proc/pressure/cpu`. When the same threads started during a rest from a load at 3 to 9%, it ended 1.3 to 4.8 s after they did, in three runs.
  - The journal hears, at debug priority, the first process of each job that steps back, and how many stepped back once the load is over: two lines for a build. The duty connects to the session bus only at a look that finds a process with a job's name, and lets the connection go once the load is over. The pressure can drop for two windows in the middle of a build too (a long link, a configure step). The journal then hears the count so far, and the build's next step back starts a new one; nothing steps forward.
  - So a build steps back within about two seconds of filling the CPUs. When it starts during another load that a look found no job in, it can take up to the current rest (at most 8 s) and a window, or less once its pressure rises over that load. A compiler that lives less than that may end before it is found. A driver's are caught through the driver.
  - With the build stepped back from its start, the app in front's 99th percentile under it fell from 8.0 ms to 3.8 ms, and the build's CPU time did not change. That was measured with all the apps in one CPU group, where a nice level works. With each app its own group, only the move helps: the app in front's 99th percentile fell from 6.5 ms to 4.0 ms, its median from 1.5 to 0.7 ms, and a terminal's from 0.50 to 0.12 ms ("Each app its own CPU group" below). Both are the duty's best case: the measurements started the build stepped back rather than running the duty.
- **Nova's own background work runs in `background.slice`** (`nova-apps-autoupdate.service`, `nova-flatpak-gl.service`): its nice 19 counted only within its own service's group. `tests/unit/session/responsive.bats` checks that every user unit of Nova's with a positive nice level or the idle I/O class runs there.

  - With the build stepped back from its start, the app in front's 99th percentile under it fell from 8.0 ms to 3.8 ms, and the build's CPU time did not change. That is the duty's best case: the measurement started the build stepped back rather than running the duty.
- **Hyprland's main thread asks for a short time slice** (`packaging/hyprland/short-time-slice.patch`).
  - That thread draws every frame; Hyprland has no render thread of its own. It asks the kernel's scheduler for a slice of 100 µs, the shortest it takes, instead of the default (2 ms on the P1), so that when it wakes for a frame while a build keeps every CPU busy, it is let in sooner. Its share of the CPU stays the same.
  - Any program may ask this for its own threads, with no capability, and it starves nothing: the thread stays a normal one, at its own nice level.
  - The threads and programs Hyprland starts later (Mesa's, what a key binding runs) get the default slice again.
  - In the VM beside a build, with the desktop's slice at 1000, a single-threaded probe that works as a compositor does (not Hyprland itself) had its 99th percentile fall from 2.05 ms to 1.06 ms and its worst frame from 4.5 ms to 2.6 ms, and the build's CPU time did not change (the table below). Mesa's driver thread, which does part of each frame's work, keeps the default slice, so Hyprland's own gain may be smaller. Nothing was measured on hardware, or on a kernel without BORE (`linux-lts`).
  - `export HYPRLAND_NO_SHORT_SLICE=1` in `~/.config/uwsm/env-hyprland` turns it off from the next login.
- **BBR paces what the computer sends** (`net.ipv4.tcp_congestion_control = bbr` in `90-nova.conf`, the module loaded at boot by `modules-load.d/nova-tcp-bbr.conf`). See the network results below.

Nothing here changes how fast a build runs alone: weights and nice levels count only while two things want the same CPU.

## How it was measured

`tools/latency-check` measures it, and every number on this page comes from it or from the same probe on the P1 itself.

- **The VM:** it boots this computer's own kernel and root file system (read-only, through virtiofs) in a VM. Every setting can be tried as root there without touching the computer it runs on.
- **The load:** a clean `cargo build -j4` of this tree, in a loop, in the apps' group, on 4 CPUs (`app/build`, another terminal's scope); with `bg`, in a background group at weight 30 instead, where the duty now moves it.
- **The apps' layout:** by default the apps' groups share one CPU group, as on a stock install; with `perapp` each is a CPU group of its own, as once any unit in `app.slice` has a CPU setting (as on Andre's P1).
- **The probes** (`tools/latency`, `nova-latency probe`): a loop that wakes on a fixed beat, works for a set time and sleeps until the next beat, as a compositor or a game does.
  - **The compositor** (S): in the session's group, a frame every 8.3 ms (120 Hz), 1.5 ms of work each.
  - **The app in front** (F): in the apps' group beside the build, a frame every 16.7 ms (60 Hz), 4 ms of work each. It stands for the browser drawing.
  - **A terminal being typed in** (T): in a group of its own beside the app's and the build's (`app/term`), 1 ms of work every 50 ms: a key's redraw.
  - A frame's lateness is the time from its beat to the end of its work, beyond the work itself: 0 means the CPU was there at once. A frame done after the next beat is a missed frame.
- **Rounds:** each configuration runs once a round, round after round, so the laptop's own load falls on all of them alike. The tables give the median over three rounds.
- **The noise:** the laptop was busy with other builds during these runs, and the VM's CPUs waited for the laptop's. At rest the VM's compositor probe had a 99th percentile between 0.17 and 4.1 ms from round to round, so only large differences in the VM tables count.
- **"Batch"** in the tables starts the whole build stepped back with `SCHED_BATCH`, as the duty leaves it once it has found it: in the VM 10 nice levels behind the probes (`nice -n 10 chrt -b 0`), as the duty puts it (nice 10 against 0); on the P1 9 levels behind, one less than the duty. It is the duty's best case: the time before the duty acts (about two seconds, and up to the current rest, at most 8 s, when the build starts during other load) and short compilers it misses are not in it.

The P1 runs (first table) used the same probes and build in systemd slices of their own (`systemd-run --user --scope` in an `nbench.slice`, its session part's weight set with `systemctl --user set-property --runtime`), pinned to CPUs 4 to 7, without touching the session's slices. They ran through the shared heavy-job queue, so the probes and the build all started at nice 10 and "batch" was nice 19. The configurations ran in a fixed order each round while the laptop's other load fell (a load average from 23 to 8). The script is not in the tree; it is these commands around the probe and `cargo build -j4`.

To run the VM experiments again (heavy, alone):

```sh
tools/latency-check --rounds 3 --secs 20 cpu base s1000 batch s1000+batch
tools/latency-check --rounds 3 --secs 20 net bbr:0:fq bbr:0:fqcodel bbr:1:fq bbr:1:fqcodel bbr:0:fq+local bbr:0:fqcodel+local
tools/latency-check --rounds 3 --secs 60 idle base nmi0 stat10
tools/latency-check --rounds 5 --secs 5 --append audit=0 idle base   # and with no --append, and audit=1
tools/latency-check --rounds 3 --secs 20 memory ttl0:2560+thpalways ttl0:2560+thpmadvise ttl0:3072+thpalways ttl0:3072+thpmadvise
tools/latency-check --rounds 3 --memory 16384 zram zstd lz4 lz4+zstd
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

### Each app its own CPU group (VM, 12-06)

The desktop's slice at 1000 in every row; the build `cargo build -j4` on 4 CPUs; median of three rounds of 20 s. Lateness in ms. Only large differences count (the noise above).

| The apps' layout | The build | Compositor p99 | App in front: median / p99 / worst | Terminal: median / p99 | App's missed frames | Build's CPU in 20 s |
|---|---|---|---|---|---|---|
| Each app its own group | as it is | 2.07 | 1.54 / 6.5 / 12.0 | 0.50 / 3.2 | 0 | 60.5 s |
| Each app its own group | stepped back where it runs (the old duty) | 2.06 | 1.78 / 7.7 / 14.2 | 0.55 / 3.4 | 2 | 61.1 s |
| **Each app its own group** | **moved to `background.slice` and stepped back (the duty now)** | **2.05** | **0.71 / 4.0 / 6.2** | **0.12 / 2.6** | **0** | **61.4 s** |
| One group for all apps | stepped back where it runs (the old duty) | 2.09 | 1.04 / 3.7 / 6.4 | 0.11 / 2.2 | 0 | 61.5 s |
| One group for all apps | moved and stepped back (the duty now) | 2.04 | 0.75 / 3.6 / 8.6 | 0.16 / 3.3 | 0 | 60.9 s |

With each app its own group, stepping the build back where it ran changed nothing, and moving it halved the app's 99th percentile and its worst frame and cut the terminal's median by four. With one group for all apps the move keeps what the step back gave. The build lost no CPU time in either: it takes what the apps leave. The probes are stand-ins for a browser and a terminal; the P1's own numbers, with a real terminal and Chrome, need a Nova with this duty installed, so they are Andre's to take (the steps are in the branch's report).

```sh
tools/latency-check --rounds 3 --secs 20 cpu s1000+perapp s1000+perapp+batch s1000+perapp+bg+batch s1000+batch s1000+bg+batch
```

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

### Memory: huge pages under pressure (VM, 4 GB, zram)

The same program and build, MGLRU at its default, with transparent huge pages for every program (`always`, Nova's) or only for those that ask (`madvise`). The VM has 4 GB: a 16 GB laptop meets the same pressure with four times the programs.

| | Swapped in | Stalled on memory: some / full | Compositor: p99 / worst / missed frames | App in front: p99 / worst / missed frames | 256 MB more took: median / worst |
|---|---|---|---|---|---|
| 2.5 GB held, `always` | 95 MiB | 0.50 / 0.39 s | 3.4 / 11.6 ms / 6 | 8.2 / 34.9 ms / 9 | 104 / 263 ms |
| 2.5 GB held, `madvise` | 350 MiB | 0.85 / 0.63 s | 3.5 / 7.5 ms / 4 | 8.3 / 14.0 ms / 2 | 181 / 625 ms |
| 3 GB held, `always` | 3,200 MiB | 5.4 / 4.3 s | 3.5 / 46.6 ms / 8 | 9.8 / 20.6 ms / 4 | 425 / 907 ms |
| 3 GB held, `madvise` | 2,968 MiB | 6.4 / 5.0 s | 3.8 / 40.9 ms / 21 | 9.7 / 17.9 ms / 10 | 678 / 1,185 ms |

Under pressure `madvise` did no better: the program waited longer for more memory, and the desktop stalled on memory as long or longer. So huge pages stay on for every program (`data/systemd/tmpfiles.d/nova-huge-pages.conf` has what they cost at rest).

### Memory: zram's compression (VM, 16 GB)

Real programs' memory pushed out to zram and read back a page at a time: five headless Chromes with Nova's web site and four long manuals open, 55 processes, and a Python holding the package databases as its own objects, 1.9 GiB in all, of which 1.6 GiB went out (`tools/latency-check zram`). "lz4, then zstd" recompressed every page with zstd once it was out, as a timer would recompress the idle ones.

| | Ratio | zram's memory for the 1.6 GiB | Pushing it out | Reading a page back: median / p99 |
|---|---|---|---|---|
| zstd (Nova's) | 4.70 | 348 MiB | 6.6 s | 5.5 / 15.8 µs |
| lz4 | 3.08 | 529 MiB | 3.1 s | 2.7 / 9.7 µs |
| lz4, then zstd | 3.10, then 4.54 | 525, then 355 MiB | 3.0 s, then 5.8 s to recompress | 5.5 / 20.3 µs |

lz4 pushes memory out and reads it back twice as fast, and holds the same memory in half as much again. Recompressed, a page costs what zstd's does, but only once something recompresses it: zram-generator sets the second algorithm up and never runs it, so it would take a timer of Nova's own (mark the pages idle for some minutes, then write `type=idle` to `/sys/block/zram0/recompress`). Its gain is then for pages that went out in the last minutes and are read back soon; every page that stays out is compressed twice. Nova keeps zstd.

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

### Network: the sender's qdisc (VM, the same link)

BBR paces what it sends whether or not the device's qdisc is fq: since Linux 4.13 TCP paces itself when the qdisc does not. Here the sender's device had fq or fq_codel (`net.core.default_qdisc`), and the slow link with its deep queue was a router's further on, or the sender's own device (`net cc:loss:qdisc[+local]`).

| BBR, the sender's qdisc | Upload | A ping beside it: median / p99 |
|---|---|---|
| fq | 47.9 Mbit/s | 52 / 153 ms |
| fq_codel (the kernel's default) | 48.0 Mbit/s | 51 / 153 ms |
| fq, 1% of packets lost | 47.7 Mbit/s | 52 / 152 ms |
| fq_codel, 1% of packets lost | 47.1 Mbit/s | 51 / 153 ms |
| fq, the sender's own link the slow one | 47.7 Mbit/s | 50 / 51 ms |
| fq_codel, the sender's own link the slow one | 47.8 Mbit/s | 50 / 52 ms |

The qdisc made no difference. On a laptop it would not even apply: the P1's Wi-Fi card, its only link, has no qdisc (`noqueue`), because the Wi-Fi stack keeps a fair queue of its own for each station.

### Idle wakeups (VM, 4 CPUs, nothing running for a minute)

| | Wakeups a second, all CPUs | Of those, the timer's |
|---|---|---|
| As Nova ships (NMI watchdog on, `vm.stat_interval = 1`) | 47.5 | 17.5 |
| `kernel.nmi_watchdog = 0` | 46.8 | 17.8 |
| `vm.stat_interval = 10` | 46.8 | 17.6 |

Nova's own settings ranged from 45.0 to 47.8 between rounds, so neither change shows.

- The NMI watchdog interrupts a CPU after 10 s of its busy cycles, never an idle one. The VM's kernel started no NMI watchdog, so the P1's own count stands in: 3,855 NMIs in 4.3 hours over all 16 CPUs, 0.25 a second while agents built on it, against about 16,000 timer interrupts a second.
- `vm.stat_interval`'s work on each CPU waits for that CPU to be awake anyway. What is left is one timer a second on one CPU.

### System calls and the kernel's audit (VM)

| The kernel's command line | One system call (`perf bench syscall basic`) |
|---|---|
| As Nova ships (no `audit=`) | 82 ns |
| `audit=0` | 83 ns |
| `audit=1` (audit on, as auditd turns it on) | 93 ns |

Audit costs a system call only once something turns it on. On Nova nothing does: the P1's kernel log says `audit_enabled=0` from boot, auditd and journald's audit socket are off, and journald collects no audit messages.

### The shell's memory, and the GPU its apps load (2026-12-06)

What the shell's process holds at rest, and what each setting of its environment changed. The installed shell, started sealed under a headless sway at the P1's 3840x2400 and scale 1.6, drawing with the Intel GPU (iris), with its library preloaded as `nova-launch-shell` does (`src/shell/alloc`) and Mesa's EGL alone. Five runs of each, turn and turn about; memory read 15 s after the start (`/proc/<pid>/smaps_rollup`), then again 6 s and 25 s after Settings was opened for 3 s and closed. "Settled" is the start of the first second with under 30 ms of CPU. Medians, MiB:

| The shell's environment | Settled | Resident | PSS | Anonymous | Threads | Settings closed +6 s | +25 s |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| As it is: Qt's threaded render loop, two never-drawn windows a screen (`Ui/AnimationClock.qml`), GTK's Qt theme | 358 ms | 194 | 110 | 85 | 37 | 213 | 207 |
| Left out: the basic loop (Qt draws on its main thread), those windows gone | 359 ms | 184 | 100 | 76 | 26 | 200 | 198 |
| The basic loop with the windows kept | 412 ms | 191 | 109 | 83 | 34 | 211 | 203 |
| Left out: no Qt platform theme (`QT_QPA_PLATFORMTHEME` unset) | 359 ms | 178 | 103 | 81 | 35 | 196 | 188 |
| Left out: jemalloc's `dirty_decay_ms:500,muzzy_decay_ms:0` | 358 ms | 195 | 109 | 85 | 38 | 210 | 207 |

- **The basic loop** would save 10 MiB and eleven threads, and animations stayed as smooth: Qt's own frame times (`qt.scenegraph.time.renderloop`) at 60 Hz while the OSD stepped, three panels opened and closed, and the OSD animated while Settings was being made, three runs of each, gave 62 frames a second at the median of each animation either way and 54 for the slowest tenth either way. It also keeps the shell's animations and timers going beside a still window alone without the two extra windows (a 1 s animation ended in 1009 ms; threaded without them it never ended). But `tests/qml/background-test.qml` failed four runs of four on it, and passed four of four threaded: as the desktop hides (a screen that moves, the boot lock), `Ui/DrawOnChange.qml` turns its updates on for a turn before the window goes, and on the main thread Qt draws a frame in that turn, without the picture, which the background has let go. Taking it needs that gate changed first.
- **No platform theme** saved 16 MiB, and the shell no longer started GTK 3, the accessibility bus and gvfs. But it left the shell with no icon theme: `folder`, `user-home`, `text-x-generic` and the symbolic icons found nothing, where GTK's theme found each in the user's theme (`gsettings` `icon-theme`). `QS_ICON_THEME` would find them, but not follow the theme as `nova-theme-apply` changes it, so the shell keeps GTK's theme.
- **Faster decay** gave back 3 MiB 6 s after Settings closed and nothing 25 s after: jemalloc's own decay returns the same pages a few seconds later. One arena (`narenas:1`) held 11 MiB more than two (drawn with the CPU, llvmpipe).
- **NVIDIA's EGL in the apps.** A session that names the discrete card itself for Hyprland (an `env-hyprland` with `AQ_DRM_DEVICES` and the NVIDIA vendor file first, for a monitor wired to the NVIDIA GPU) handed both to every app too: the shell, Xwayland and Chrome's GPU process each mapped NVIDIA's EGL, 39 MiB resident and 13 MiB PSS each, while only Hyprland used the card. `nova-hw-desktop-gpus` now gives the apps the list without the card and its driver, unless the card is the list's first, which Hyprland then draws on (`docs/hardware/thinkpad-p1-gen4i.md`).

## Settings: opening, searching and changing

Settings is a shell window that is unloaded when it closes, so everything it does as it opens it does again at every open, on the shell's UI thread: while it runs, the shell draws nothing.

**What was wrong:**

- **The search's index:** 300 ms after every open, Settings read `Panel.qml` and every page's QML and took them apart (`SettingsSearch.js`) to know what each page says. That was most of the open's UI-thread time, and it came again whatever was on the pages.
- **Keyboard Shortcuts' list:** opened on that page, Settings ran `nova-shortcuts --json` twice, once for the page and once for the search.
- **After each change:** Settings read the whole of `nova-settings state` again, some 300 processes, though a change to the window borders can alter only the appearance.

**What changed:**

- **The index is made ahead of time.** `tools/settings-index` runs the same `SettingsSearch.js` under Quickshell and writes `settings/search-index.json`, committed; Settings reads that file. `tests/qml/settings-search-test.qml` fails while the file is not what the pages' QML gives now, so a page's new row cannot be forgotten. The search finds the same: 861 searches (every page's name, every alias, every row's and section's label and option, each whole, in lower case, its first and last word and its first three letters) list the same rows in the same order before and after.
- **Keyboard Shortcuts hands its list to the search** (`ShortcutsView`'s `answered`, `SettingsIndex.told()`), which runs the command only when the page has not.
- **A change reads back only what it can alter.** `nova-settings state <section>...` reads those sections alone, and Settings names the ones a change's command can alter (`settings/StateSections.js`). Sections that depend on each other are read together: whatever `shell.json` makes (the bar, its clock, the lock's times, the night light, Do Not Disturb, Screen Time) after any change by a command that writes `shell.json` (`nova-time`, which writes only the automatic zone, reads `time` alone), since switching Screen Time on also puts it on the bar. A command not named there has the whole read again, and so does every open.

**How it was measured:** sealed (`bin/seal`: its own home, no session bus, offscreen Quickshell), on the P1 while other builds ran (a load average of 6 to 11), main's tree and this one back to back in the same run. The UI thread's time is its CPU time (`/proc/<pid>/task/<pid>/schedstat`) over the 2.5 s after `open()`; processes are counted in the seal's own PID namespace. Medians of 9 runs (15 for the command alone), with the default Hyprland config's 187 shortcuts.

| | Before | After |
|---|---|---|
| Open on Wi-Fi: UI-thread time until idle | 127 ms | 51 ms |
| The search's index, read | 161 ms (170 ms wall) | 17 ms (17 ms wall) |
| The first key, the index not read yet | 155 ms | 37 ms |
| Each key after it | 3.6 ms | 3.3 ms |
| Open on Keyboard Shortcuts: `nova-shortcuts` runs | 2 | 1 |
| Open on Keyboard Shortcuts: UI-thread time until idle | 1,888 ms (795 to 4,168, mostly rising from run to run) | 584 ms (462 to 670; the rest is the page's own work) |
| A change of the window borders, read back | 171 ms, 315 processes | 22 ms, 44 processes |
| A change of the lock's time, read back | 173 ms, 315 processes | 18 ms, 21 processes |
| A change of what the lid does, read back | 155 ms, 315 processes | 45 ms, 44 processes |
| `nova-settings state`, the whole | 172 ms, 314 processes | 154 ms, 313 processes (the same answer) |

The sections alone, as a change reads them: `appearance` 19 ms (43 processes), `shell.json`'s six 16 ms (20), `battery` 34 ms (43), `performance` 13 ms (14), `displays` 13 ms (11), `time` 29 ms (23), `input` 20 ms (20), `apps` 145 ms (80: the list of default apps is most of the whole's time).

What it costs: something changed outside Settings while it is open (a battery's health, a fingerprint reader plugged in) used to show at the next change of anything; now it shows at the next open, or the next change in its own section. The displays still follow Hyprland as they change.

The bench is not in the tree: a QML file that opens Settings through its `Panel` as the shell does and reads those counters, and `nova-settings state` timed alone.

### Hyprland's graphics memory (the P1's Intel GPU)

What the kernel counts for Hyprland on the render node (`/proc/<pid>/fdinfo`, `drm-total-system0`) is mostly other programs' memory: every buffer it shows, a window's or the shell's, is imported, and counted there as well as in the program that made it.

- On the P1 (2026-12-06, read only, one 2560x1440 display at 100 Hz, six windows): 405.8 MiB in all, of which 265.1 MiB shared with its clients. Hyprland's own is the rest, 140.8 MiB.
- In a nested Hyprland at 3840x2400 and scale 2: 21 MiB at the start. The shell's wallpaper on the background layer brought it to 308 MiB, 200 MiB of it the wallpaper's buffers, shared. Two windows that draw in shared memory (foot) added 172 MiB of Hyprland's own, about five times their size each; at 2560x1440 and scale 1, 56 MiB, about four times.
- Nothing there is Nova's to cut: Hyprland's logo and splash are off already (`data/hypr/behavior.lua`), and the group bar's and the stencil's patches took 208 MiB off at 4K before (`packaging/hyprland/PKGBUILD`).

### Around a sleep: the `nova-sleep` hook (a fake `/sys`, on the P1)

systemd-sleep runs its hooks side by side and waits for all of them twice: before the suspend, and after the wake before logind tells the session it is awake (`PrepareForSleep(false)`, on which the network and the fingerprint reader come back). `nova-sleep` was bash: on a fake `/sys` the size of the P1's (the tests' fake ThinkPad, grown for this measurement alone to 87 wakeup sources, 29 USB devices, 24 I2C, 28 PCI, 9 DRM connectors and 27 inputs) it started 255 processes before a sleep and 199 after, 95 and 87 of them programs (`timeout`, `systemd-ac-power`, `logger`, `sort`, `find`, `awk`), counted with `strace -f`. It is Rust now and starts none: it reads the files itself, decides whether it is on its charger as `systemd-ac-power` does, and sends its entry to the journal's socket.

Medians of 21 runs, the old and the new taking turns, each on a fresh fake computer, the old with the real `timeout` and `systemd-ac-power` (its `logger` a stand-in that appends to a file), on the P1 under a load of about 3:

| | before the sleep | after the wake |
|---|---|---|
| the tests' ThinkPad (`fake-computer.bash`) | 37.2 → 1.6 ms | 36.7 → 1.3 ms |
| the P1's size | 99.0 → 2.5 ms | 85.7 → 1.9 ms |

Old and new wrote the same entries and left the same files on 21 scenarios (the 11 tests `hook.bats` had then, two batteries, odd values, an unwritable run folder, names with control characters and bytes that are no UTF-8, the P1's size), and on this computer's real `/sys`, read as an ordinary account. Most of those scenarios are tests in `hook.bats` now, with the values the old hook gave. The comparison left out one field, whether it is on its charger: the old asked `systemd-ac-power`, which reads the real `/sys` and not the fake one. The new decides it as `systemd-ac-power` does, which `hook.bats` and the Rust tests try, and on the real `/sys` the two agreed. Where they part: the old globbed and sorted in the system manager's language (en_US), the new in C's byte order. That changes the order of names in a field. Where wake-up sources tie on their count of events and there are more than four, it can also change which four the entry names.

Leaving the logging to run on after the wake, as first planned, would save nothing: the hooks run inside `systemd-suspend.service`, a oneshot, and in a test under systemd 262 a child left behind was killed as the unit ended, its entry lost, or, ignoring that, waited for.

## The power policy (the P1)

Measured on the P1, plugged in, a monitor on the discrete card and Hyprland holding it, with other work running: the median of 9 runs, by the clock around the command, and the programs it started by `strace -f -e trace=execve`.

| | Before | After | What changed |
|---|---|---|---|
| `nova power status` | 314 ms, 28 programs | 48 ms, 11 programs | One `fuser` for every node of the card rather than one a node (each walks every process's open files, about 25 ms), and the power mode from the bus by `busctl` rather than `powerprofilesctl`, which is Python (80 ms). The output is the same, byte for byte. |
| `nova power status -v` | 328 ms, 47 programs | 67 ms, 30 programs | The same two. |
| A boot at a desk (a USB-C monitor that charges it, on the discrete card) | `nova-power.service` 2.83 s, uwsm held 2.0 s for `graphical.target` (the journal of 2026-12-06) | the 2 s wait gone, by the tests (`src/power/test/roundtrip.sh`: 20 ticks of 0.1 s to none); the boot itself is Andre's to time | The wait for a desk asks the discrete card's connectors first: nvidia-drm, with no desktop yet, had the monitor `unknown` for the whole wait, and the battery's policy ran before the plugged-in one (fact 59). |
| The GPU's retry after every plug, boot and resume | a run of `nova-power gpu-auto` two minutes after each run of the policy (107 ms of CPU, and a look at the discrete card's connectors while it is on the bus); the journal has 26 runs of the policy in 18 hours of 12-05 and 29 in 27 hours of 12-03 | none: only after a card that would not go, as before, or one turned on that its driver has not registered (five runs at most) | A plug event merged into a run under way is the next run's by `nova-power.path`, at once rather than two minutes later. |

## CachyOS: what Nova takes and what it leaves

| CachyOS | Nova | Why |
|---|---|---|
| The BORE scheduler | **Kept** (in `linux-nova` already) | No worse than plain EEVDF in the numbers above; the differences are within the VM's noise. |
| sched_ext `scx_lavd` | **Left out** | No better than BORE here, and the build lost 6%. |
| sched_ext `scx_bpfland` | **Left out, for now** | The best scheduler alone, but the build lost 12%, and it needs a root daemon loading a BPF scheduler at boot. Nova's two settings come close with no loss to the build. The kernel has sched_ext, so it can be tried later. |
| ananicy-cpp with its rules for thousands of programs | **Replaced** by the `batch-jobs` duty | Twenty-one names instead of thousands, looked at only while something waits for a CPU, and nothing at rest. ananicy-cpp too sets only nice levels and classes where a process runs, which an app's own CPU group outweighs; the duty moves a job behind the apps. |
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
| Xwayland, with xsettingsd beside it, woken by every browser | 29.4 MB PSS (89.6 MB RSS) and 6.1 MiB of graphics memory, xsettingsd 0.4 MB PSS (4.5 MB RSS), from the first browser start on, with no X11 app open | Left asleep: a browser's GPU process on Wayland opened X only to ask for NVIDIA's driver, and the starter now closes that connection unanswered (`src/session/xwayland`, see `ARCHITECTURE.md`). Chrome with Nova's flags in a sealed headless sway, three runs each: before, it woke the X server 3 times in 3, which then held 24.4 MB PSS (58.3 MB RSS, the median); after, the server slept 3 times in 3, and an X11 client (`xprop`) still woke it 3 times in 3. |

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

## Other kernel settings: what Nova takes and what it leaves

Measured on 2026-12-06 and 12-07 (the tables above), from a list of suggestions for Nova.

| Suggestion | Nova | Why |
|---|---|---|
| `net.core.default_qdisc = fq` for BBR | **Left out** | BBR paces itself without fq, and fq and fq_codel gave the same upload and ping. A Wi-Fi card has no qdisc for it to change. |
| `kernel.nmi_watchdog = 0` | **Left out** | No change in idle wakeups, and 0.25 NMIs a second on the whole P1 under load. It is the only thing that reports a CPU stuck with interrupts off, which counts on a laptop that has hung. |
| `vm.stat_interval = 10` | **Left out** | No change in idle wakeups, and the memory figures in `/proc/meminfo` and `/proc/vmstat` would lag up to 10 s. |
| Transparent huge pages only for programs that ask (`madvise`), on 16 GB | **Left out** | Under memory pressure it swapped as much or more, and the desktop stalled as long or longer. At rest it saves about 10 MiB. |
| zram with lz4, and zstd to recompress idle pages | **Left out, for now** | lz4 halves the time to push a page out and read it back, but needs half as much memory again, and recompressing needs a timer of Nova's own: the gain is for pages read back within minutes, while a page that stays out is compressed twice. |
| `audit=0` on the kernel's command line | **Left out** | Audit is off already, and a system call cost the same. It would also drop the kernel's own audit records from the journal, such as the line for a process seccomp killed. |

## The terminal

### The prompt in a git repository

At every Enter in a repository, the prompt (`data/bash/bashrc`) ran three git processes: git's own prompt (`__git_ps1`, for the branch), `git config` (the check that no program the repository's own settings name runs) and `git status` (the marks). Now, once a prompt has seen a repository, `git status` is the one process, as a rule:

- **The branch** is read from `HEAD`, as git's prompt reads it, wherever git's prompt would say the branch alone. A commit checked out, something under way (a rebase, a merge, a bisect), refs in reftable, `GIT_DIR`, a repository that is not the user's, and the user's own `GIT_PS1_*` settings for more still go to git's prompt.
- **The check of the settings** is kept per repository, while what it read is as it was: the system's, the user's, the repository's and its worktree's settings files, compared by their words (a file unpacked or copied keeps an old time), and the environment that names them.

What is kept is used only where the prompt can tell, without running git, that git will open that same repository from the folder. The prompt looks as git looks: from the folder's real path, not the path through a link; up to the first `.git`, a folder or a `.git` file as git reads it, that passes git's own test of a repository; and it gives up at a folder with a `HEAD` in it (git may take that folder for a repository), at another file system (where git stops), and at a `.git` that is a link. Nothing is kept with `GIT_DIR`, `GIT_WORK_TREE`, `GIT_CEILING_DIRECTORIES` or any other of git's variables for where to look, nor where any settings file reads another (`include.path`, `includeIf`), the user's own too. There the prompt runs its three git processes, as before. As a second guard, the prompt's `git status` takes no bare repository git finds by itself (`safe.bareRepository=explicit`).

The prompt as drawn is the same, byte for byte, with and without colour, at every prompt of 38 scripted sessions, and nothing a repository's settings name ran in any. The sessions are: clean, changed, staged and new files; a commit or tag checked out; a rebase, merge, cherry-pick and bisect under way; a repository `GIT_DIR` names, and `GIT_DIR` as a path from the folder; inside `.git`; no repository; one not the user's (`safe.directory`); 40,000 files; a worktree; a submodule; no commit yet; a file watcher and a filter of the repository's; settings read from another file, the repository's or the user's; a branch name with control characters; reftable; `GIT_PS1_SHOWUPSTREAM` and the like; settings changed while the shell sits there; a folder laid out as a repository inside a cloned one; a folder that is a link into another repository; a path through a link; a `.git` link or `.git` file pointed elsewhere; `GIT_CEILING_DIRECTORIES`; a repository inside another, and one whose `HEAD` is gone, unreadable or not a `HEAD` to git. The one difference: with `GIT_CONFIG` set, the old check read that file alone and missed a filter of the repository's, which `git status` then ran; it is found now.

Time per Enter, from the prompt's hooks to its text, in an interactive bash (median of 61 prompts, median of three rounds, the P1 under other agents' load):

| | Before | After |
|---|---|---|
| This tree (a worktree, 2,061 files), without mise | 8.07 ms | 5.39 ms |
| `~/Projects/nova`, without mise | 7.87 ms | 5.46 ms |
| This tree, with mise's own hook | 19.2 ms | 16.7 ms |
| This tree, an include in the user's `~/.gitconfig` (five rounds) | 7.98 ms | 8.71 ms |

With an include, the prompt runs the same three git processes as before, and the rest is its own look at where git will find the repository and at what it would keep.

What is left is mostly `git status` itself and, where mise is installed, mise's hook, which runs `mise hook-env` at every prompt (about 10 ms, inside or outside a repository).

## The clipboard history

What a copy cost, measured on the P1 on 2026-12-06 in a seal with a headless sway (the median of two series of 41 runs; the programs started counted under `strace -f`), and what the shell holds with a history like the P1's (150 entries, 28 of them images; six runs each way):

| What | Before | Now |
| :--- | :--- | :--- |
| A text copied | 18 ms and six programs started: `capture.sh`, and through it mkdir, dirname, `wl-paste --list-types`, grep and Perl with Encode and JSON::PP | 0.5 ms and one program, `nova-clipboard-capture` |
| Cleaning up after copies | `prune-images.sh` (52 ms and 144 forks, with 28 images) and `nova-clipboard-open --prune` (6 ms), five seconds after every copy | Only once an entry leaves the history (dropped off the end of a full one, deleted, or cleared), only for the kind that left, and once more a minute on for the files a prune spares as new |
| What the history keeps of its own writes, after ten copies in a row | The whole history's JSON for each write not read back yet (eight, 1.42 M characters, in three runs of six) and for the one it holds (181 K) | Their md5s, 32 characters each |

`nova-clipboard-capture` prints the Perl's line byte for byte. It was compared with it on about 34 million inputs (every string of up to three bytes, 17 million four- to six-byte strings of the bytes that matter, 240,009 random copies), and `tests/unit/shell/clipboard-text.bats` keeps the Perl as its reference for a corpus of 570 copies. It is a program of its own rather than part of `nova-sessiond`: `wl-paste --watch` starts a program per copy either way, and the daemon would need a Wayland clipboard client of its own and would hold every copy in a process that never ends.

Left as it was: the picker keeps its rows, and their pictures, while it is shut. Dropping them at each close freed less than the shell's heap moves between runs of the same code (a reading three seconds after start went from 40 to 75 MB), and the pictures then came back more slowly at the next open on a busy computer (up to seconds, against 0.2 s), as their thumbnails had to be made again.

## What was checked and left as it is

- **The shell's heavy helpers stay in the desktop's slice.** The screen recording (`gpu-screen-recorder`, which encodes on the graphics card) and Quick Look's decoders are started by the shell or Hyprland, so they run in `session.slice` with its weight of 1000, and the batch duty leaves them alone there. That is right for both: a recording must not drop frames to a build, and Quick Look's decoders are short (a page of a PDF in 0.12 to 0.14 s, a 24-megapixel photo in 0.4 s on the P1, below the duty's two-second window) and the user waits for each. The recording's finishing pass is another matter. It is `ffmpeg`, which copies the video and evens out the sound in about a second (1.3 s of CPU for 30 s of 2560x1600 at 60 fps on the P1), or, when the recording starts with warm-up packets, encodes the whole video again with libx264: 124 s of CPU for those 30 s (36 s on 4 threads), which in `session.slice` would come ahead of every app. It runs in a scope of its own in `background.slice` (`nova-capture-screenrecording`).
- **Batch jobs left out of the list:** `git pack-objects` runs under the name `git`, which is too broad to step back; `vipsthumbnail`, `pdftoppm` and `rsvg-convert` end well inside the two-second window.

## The menu's apps

Measured on the P1 on 12-06; each number is a median.

- **The scan is one Rust program** (`nova-app-library`, `src/shell/app-library`), run by `services/AppLibrary.qml` when the apps change. It was two: `hidden-entries.sh` (bash, `find`, `sort`, `awk`, and `nova-pacman-local`'s greps over pacman's database) for the entries the menu leaves out, 74 ms on the P1's own data (7 runs); and a `find` of every app, device, category and legacy icon on disk, 68 ms (7 runs) for 4,070 lines, which the shell then sorted through on its UI thread for the forty-odd names its entries give.
  - Now the entries and pacman's database are read on one thread and the icon folders on another, and the shell hands over only its entries' icon names: 14 ms on the same data (15 runs). It found the same 26 entries to leave out and the same file for all 993 names the old `find` gave a file for; `tests/qml/app-library-parity-test.qml` runs the old scripts, kept as they were, and the new scan on a tree of every case.
  - In the seal, as the shell sees it (an `AppLibrary` made, until both lists are set): 83 ms before, 16 ms after (3 rounds of 11, the system's 19 entries).
  - The audit's 5 ms is not in reach: only listing `/usr/share/icons` (44,000 entries in 936 folders) takes 9 to 13 ms. Reading the files lists of the packages that could be a helper's took 14 ms until the scan passed over each list with no line ending as the entries' paths end: 5 ms (3 runs each).
- **The shell's JS heap** (`/memfd:JSGCHeap:QtQml`, its RSS after a `gc()`, in the seal) grew by 2.4 MB with the old scan, which kept a file for each of 995 icon names, and grows by 52 kB with the new, which keeps those of the 16 names the entries give.
- **The menu opens as fast as before:** 31 ms before and 32 ms after (opened and closed 11 times, three rounds; the first opening, which reads the menu's files, 150 to 250 ms either way). Its Apps list's work in the library (the rows, and each row's icon) is 0.06 to 0.13 ms either way.
- **A launch's OSD** (up after two seconds with no window, down when one comes) is called up and put away in the shell, where each was a `nova-shell osd` run. Since `nova-shell` is Rust (below), that saves little: with no shell to answer, in the seal, a call took 5.2 ms, and `/usr/bin/true` 5.0 ms measured the same way (15 runs each); the Bash `nova-shell` took 28.6 ms, about 20 ms of it CPU.

## The lock screen

The lock's own costs, measured sealed on a headless sway (request to `secure`, the median of nine runs), and the sleep's lock script against a stand-in shell that answers at once:

| What | Before | After | What changed |
| :--- | :--- | :--- | :--- |
| Super+Ctrl+L on one screen | 505 ms | 13 ms | The compositor is asked at once where the screens have settled. Only a lock taken while a screen comes or goes waits the 500 ms. |
| The boot's lock on two screens | 508 ms | 17 ms | Asked at once where every screen it knows of is up, as it already was for one. |
| `fprintd-list` run at a lock, a finger enrolled | every lock | none | Whether a finger is enrolled is kept from the last answer, and asked again only as `plugins/lock/Service.qml` lists. The scan itself still asks fprintd at every lock (`pam_fprintd`), and starts it again where it has exited after 30 s idle. What is saved is the `fprintd-list` process, not fprintd's start. |
| fprintd before a sleep | asked and scanning as the computer froze | left alone until the wake | `lock sleep` and `lock now` hold the reader until the wake, the lid opening, or 10 s. |
| `nova-system-wake` at an unlock with the screens on | most finger unlocks (no key or pointer move in the 2 s before), few password ones | none | Run only where the lock turned the screens off. |
| Before a sleep: from the lock secure to the script done | 62 ms | 11 ms | The shell writes the script's token to `$XDG_RUNTIME_DIR/nova/lock-secure`, and the script reads it every 20 ms with no process started. The figure is the mean over eight lock times from 10 to 185 ms. |
| Processes the sleep's lock script starts | 13 to 17, four more for every 100 ms the lock takes | 6 | Its old poll started `nova-shell`, `timeout`, `qs`, `jq` and `sleep` every tenth of a second. With the real `qs ipc`, slower than the stand-in, the old poll cost more than shown. |

`tests/qml/lock-fingerprint-test.qml`, `lock-sleep-test.qml`, `lock-screens-test.qml` and `tests/unit/session/sleep-lock.bats` check the behaviour behind each row (the lock asked at once, fprintd's answer kept, the reader held before a sleep, the token, `nova-system-wake` run only where the lock darkened the screens) and the orderings the lock keeps. The timings and process counts come from benches run for this change, which are not in the repository.

## What could go further

- **The lock's backdrop is read twice** (`plugins/lock/LockView.qml`): once in full to learn that it is there (about 2 ms a screen, mostly copying 271 KB into a JavaScript buffer), then by the picture itself (0.2 ms). With the lock now taking about 13 ms, that is about 15% of it. A cheaper look that still says nothing in the log for a missing file, and still shows the backdrop in the first frame, is the next step.

- **The compositor at real-time priority** cut its 99th percentile from 3.0 ms to 0.11 ms in the VM. KWin does this, as `SCHED_RR` with the capability it is given. Hyprland has no such code: it would be a patch to Nova's Hyprland package plus `setcap cap_sys_nice` on its binary. rtkit cannot do it safely, because it needs an `RLIMIT_RTTIME` that kills a compositor busy for longer.
- **A shorter EEVDF slice for the compositor's thread** (`sched_setattr`'s runtime for a normal task) is not measured yet: `tools/latency-check cpu s1000 s1000+slice500`.
- **The duty itself in the VM.** The "batch" rows above are its best case. Running `nova-sessiond`'s `batch::run` in the guest would measure the time before it acts. The move itself is proved with a real user manager in `tests/unit/session/batch-move.bats`.

- **The compositor at real-time priority** cut its 99th percentile from 3.0 ms to 0.11 ms in the VM, and to 0.13 ms against the short slice's 1.06 ms (the time slice table). KWin does this, as `SCHED_RR` with the capability it is given. Hyprland has no such code: it would be a patch to Nova's Hyprland package plus `setcap cap_sys_nice` on its binary, a capability Hyprland would have to drop again before it loads plugins and its Lua config, and a compositor that spins at `SCHED_RR` holds a CPU. rtkit cannot do it safely, because it needs an `RLIMIT_RTTIME` that kills a compositor busy for longer. The short slice takes half the lateness with none of that.
- **The shell's heavy helpers run with the desktop's weight.** The screen recording's `ffmpeg` (its encode and finishing pass) and Quick Look's decoders are started by the shell or Hyprland, so they run in `session.slice` with its weight of 1000, and the batch duty leaves them alone there. They should be started in `app.slice` or `background.slice` instead (`systemd-run --user --slice=…`).
- **The duty itself in the VM.** The "batch" rows above are its best case. Running `nova-sessiond`'s `batch::run` in the guest would measure the time before it acts.

## Calls to the shell (`nova-shell`)

Scripts, Hyprland's keys, the shell's own processes and `nova-session-guard` call a function of the running shell with `nova-shell <target> <function>`. It was a Bash script that ran `timeout` and `qs ipc call`: a Quickshell that loads its Qt libraries to write a message of some 30 bytes to the shell's socket. `nova-shell` is now a Rust program (`src/shell/ipc`) that writes the same bytes to the same socket itself, found as `qs ipc -n` finds it, and words the answer as the script did. What it does not read as Quickshell 0.3.2 writes it (another Quickshell's lock file, two shells to choose from, arguments the function cannot take) it leaves to `qs ipc`, as the script ran it.

Measured against a real Quickshell, offscreen, in a sealed run on the P1 while other builds ran (`lock state`, which answers a word):

| | One call: median of 50 | The first call | Programs started | CPU for 50 calls | One ask of the guard's with no shell (median of 20) |
|---|---|---|---|---|---|
| Before (Bash, `timeout`, `qs ipc`) | 44 ms | 34 ms | 3 (bash, timeout, qs) | 1.69 s | 32 ms |
| After | 0.9 ms | 1.6 ms | 1 | 0.04 s | 1.1 ms |

`nova-session-guard` asks the lock for its state until the shell says it is secure, which took 8.7 s at this boot: an ask about every quarter of a second, each of which started a Quickshell beside the shell that was starting. It asks 75 times at most, as before, now 240 ms apart rather than 200, so that its deadline while no shell runs stays the 18 seconds it was when each ask took some 40 ms of its own (32 to 44 ms above). An inotify watch on a file the lock would write was not built: the guard would then trust a file any of the user's programs can write, rather than the shell's own answer.

## The menu and the Calculator

Super+Space's menu and the Calculator window are typed into a key at a time, so the work done at each key is what makes them feel slow. Three things were measured (December 2026, the P1 and the sealed QML tests under a headless sway):

- **Sums.** The menu waited for the keys to rest 50 ms, then started a `qalc` for the sum, which took about 34 ms to start and answer. The Calculator window started one at every key. Now plain arithmetic (numbers, `+ - × ÷ * /`, `^` to a whole power, brackets, signs) is worked out in the shell (`Calculator.js`'s `quick`), and only when it prints exactly what qalc would; anything else goes to a `qalc` that stays while the menu or the window is open (`Qalc.qml`) and answers in well under a millisecond. It is started with `setpriv --pdeathsig TERM`, so it ends with the shell, and it is ended as the menu or the window closes. It reads sums through readline, so it is told the screen is 100,000 columns wide (at 80, a longer sum came back moved sideways) and given no inputrc. A sum that starts with a name (`pi*2`) or anything else no sum starts with (`→`, `?`, `#`), holds a control character (which readline would take for a key), or uses qalc's history (`ans`) still gets a `qalc` of its own, and so does any sum the one that stays does not answer, so its answer is the one it had before.
- **The list.** Each key cleared the menu's list and made every row again. The list is now changed in place (`MenuWindow.show`, `MenuModel.rowIds`): a row still listed keeps its delegate and icon, and only what changed is set.
- **The guards.** Every `when:` and `checked:` runs in one bash script each time the menu opens, after it is shown. The slowest, Stop Recording's `nova-session-pgrep`, is now answered by the bar's recording indicator, which already looks for the same recorder, whenever it is on the bar and has looked.

| | Before | After | How |
| :--- | :--- | :--- | :--- |
| Menu: a key to a sum's answer | 86–96 ms | 0 ms (plain arithmetic); 2–3 ms (a conversion, 37–39 ms for the first after opening, which starts qalc) | sealed, real qalc, median of 25 |
| A sum through qalc | 33.9 ms (a qalc started for it) | 0.35 ms (the qalc that stays; 29 ms to start it, once an opening) | median of 21 |
| Menu: the list at each key typed ("settings" and back) | 1.7 ms | 1.1 ms | sealed, `menu.filter` and a layout, median of 3 runs of 30 rounds |
| Menu: opening, to its rows laid out | 2.2 ms after a search; 3.5 ms reopened as left | 1.9 ms; 0.3 ms | sealed, median of 3 runs of 30 rounds |
| Menu: the guard script at each opening | 52.3 ms, 31 processes | 24.8 ms, 28 processes | the P1's tools, interleaved, median of 41 (a load average of 4; 39.6 ms before at a lower load) |

The shell's own answers are checked against qalc's: `tests/qml/calculator-quick-test.qml` gives some 550 sums to both (CI installs `libqalculate` for it), and a run of 7,500 random sums found no difference. Opening the menu is the key's global shortcut, which the shell takes with no process started (see the keys below); these changes do not touch it.

Left as they are, measured:

- **Guards marked `"once"`.** Most guards can change while the shell runs: a program installed (`command -v tesseract`, which bash answers without starting anything), a Bluetooth touchpad or a USB Wi-Fi stick plugged in, hibernation as swap and memory change, power-profiles-daemon stopping. `nova-hw-battery` comes closest to fixed, but it is written for a battery that goes away (a Surface Book's base), and it takes about 1.2 ms of the script.
- **The other guards from the shell's state.** The three rfkill reads take about 0.7 ms each, and the power modes are read by the shell only while something shows them.

## Keys: no process for a press

Many of Nova's keys started a command for every press. Now:

- **The menus, the panels, the notifications and the media player** (35 keys in `data/hypr/keys/desktop.lua` and `media.lua`) are the shell's global shortcuts, `nova:<name>`, handled in `src/shell/services/ShellKeys.qml`, as the volume and brightness keys already were. Before, Hyprland started a process for each press, which ran `sh`, then `nova-shell` (and, for a menu, `nova-menu`'s bash first) to make the call above.
- **Four window keys** (SUPER + O, CTRL + ALT + DELETE, SUPER + CTRL + F, SUPER + BACKSPACE) are Lua run inside Hyprland (`nova.actions` in `data/hypr/keys/windows.lua`), the same steps their `nova-hyprland-window-*` scripts sent. Before, a press started bash, `jq` and a `hyprctl` for each step.
- **Without the shell** (starting, restarting, or gone) a shell key does nothing, as its command did then: the command had nothing to reach either, and its error went nowhere. The lock, power button, lid and session keys are still commands and work without the shell, and closing every window is now Hyprland's own.

| Key | Processes a press, before | After | Before: time until the shell or Hyprland has it (median) |
|---|---|---|---|
| A notification or media key (`nova-shell …`) | 1 (`sh`, `nova-shell`) | 0 | 2.3 to 2.4 ms |
| A menu key, Shift + Play (`nova-menu …`, `nova-audio-source-switch`) | 1 (`sh`, bash, `nova-shell`) | 0 | 3.4 to 3.7 ms |
| SUPER + O (pop out) | 10, 7 of them `hyprctl` | 0 | about 57 ms (9.7 ms with a stand-in `hyprctl`) |
| CTRL + ALT + DELETE, 3 windows | 8, 5 of them `hyprctl` | 0 | 6.9 ms with a stand-in `hyprctl` |
| SUPER + CTRL + F, SUPER + BACKSPACE | 5, 2 of them `hyprctl` | 0 | 4.9 and 4.3 ms with a stand-in `hyprctl` |

How it was measured:

- In the seal (`bin/seal`: nice 10 and the lowest CPU weight, so the times are high and noisy), with the shell running on a headless sway: each command timed 31 times (the window scripts 21 times) as Hyprland runs it, `/bin/sh -c '<command>'`, and its processes counted once under `strace -f`. The process Hyprland forks for the command is the one counted for a shell key: `sh` runs the rest in it.
- The window scripts ran against a stand-in `hyprctl` (a bash script, 1.3 ms a call), since no Hyprland runs in the seal. A real `hyprctl activewindow -j` on the P1 took 8.1 ms (median of 31, 3.1 ms at best, while agents were building), so SUPER + O's seven calls cost about 57 ms there.
- After: the shell's own part of a key, `ShellKeys.press()` on a stand-in shell, takes 0.4 to 1.2 µs (median of 5 runs of 20,000 presses). Hyprland hands the key over as one Wayland event, and the window keys run inside Hyprland; neither can be timed without a Hyprland, which the seal does not run, so those are not measured.
- What the shell then does (opening a menu or a panel) is the same before and after, and is not in these times.
- The shell's memory 5 s after it starts did not change: 655 MB before, 653 MB after (median of 5 runs each).

## The boot

Measured on the P1 from the journal of eight boots (2026-12-02 to 12-06), each step's median:

| Step on the way to the desktop | Before | After |
|---|---|---|
| `/boot` mounted, which `local-fs.target` waits for (P1 notes, fact 65) | 1.01 s | not timed yet: it takes a restart on the P1 |
| systemd's TPM measurements: `leave-initrd`, `sysinit`, the login's (fact 66) | 77 + 38 + 61 ms | skipped without `nova.tpm2`; not timed yet |

- **The EFI partition's `vfat` loads in the initramfs** (`data/boot/mkinitcpio/10-nova.conf`). Loaded from the real root, it waited for the NVIDIA driver's own load, and the boot waited with it.
- **systemd's PCR measurements run only with `nova.tpm2`**, like the TPM's key setup (`data/systemd/system/tpm2-measure.conf`).
- **Left as they are, and why:**
  - **`/boot` as an automount** would not help: `systemd-boot-random-seed.service`, ordered before `sysinit.target`, opens `/boot` as soon as it can, and would wait for the same mount.
  - **Limine's `timeout: 0`** boots without looking at the keyboard at all (Limine 12.11's `menu.c` goes straight to the entry), so a held key could no longer open the menu, and with it the snapshots, when the system no longer starts. `nova recovery`'s one-shot menu works with any timeout.
  - **`NetworkManager-wait-online`** never ran at boot: nothing the boot starts wants `network-online.target`, only the timers that need the network.
  - **`greetd` after the network:** systemd's own `systemd-user-sessions.service` waits for `network.target`, and the autologin's PAM stack refuses a login until it has run (`pam_nologin`). That wait is NetworkManager's start, a median 0.4 s past the step before it, and its Wi-Fi backend is where it can shrink.
  - **`linux-modules-cleanup`** is on no unit's path: nothing waits for it. It takes 0.2 to 0.3 s beside the boot, and about a second once after a kernel update.
  - **logind's 15 s `HoldoffTimeoutSec`** gives a dock's displays time to come back after a wake before a shut lid means sleep. No docked wake has been timed yet, and a docked start here spends 3.3 s in one NVIDIA flip timeout alone, so 5 s would leave a slow dock almost no room.
