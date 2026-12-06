# Performance

This page covers how Nova keeps the desktop responsive while something heavy runs (a build, a video encode, a big copy), what was measured to choose each setting, and which of CachyOS's tunings Nova takes and which it leaves.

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
  - Each moves out of the app's or the terminal's scope into a scope of its own, `nova-batch-<job>-<pid>.scope`, in `background.slice` (`background-graphical.slice` for the graphical session's apps, which ends with the session as they do). The duty asks the user's own systemd for it on the session bus (`StartTransientUnit` with the processes' PIDs and `Delegate=yes`), and moves the rest of the same job (the same process group) it finds later into the same scope (`AttachProcessesToUnit`, which systemd allows only into a delegated scope). systemd ends the scope once its processes have, and systemd-oomd may end what runs there, as it may an app (`background.slice.d/10-oomd.conf`).
  - Each also gets nice 10, `SCHED_BATCH` and the idle I/O class, every thread, as before: those order it behind the other tasks of its new group, and the I/O class counts across groups.
  - What a moved job starts later starts in its scope, inherits that priority and keeps it, whatever it is. The app `make run` starts runs behind the apps, and so does `sudo pacman` under `makepkg -si`.
  - An `ffmpeg` run in a terminal steps back too, once the CPU is contended: a recording as well as an encode.
  - Only the user's processes in `app.slice` step back (an app's, a terminal's). The desktop's own helpers run in `session.slice`, and are left alone: the shell's screen recording and Quick Look's decoders, which are `ffmpeg` too (see "What was checked and left as it is").
  - Only a process right in an app's or a terminal's scope moves. One in a scope that has a CPU setting of its own (the development tools' heavy-job queue at weight 1, which would gain from a move), in a user service, or in a group a scope made inside itself (a container's, a Flatpak's sandbox) steps back where it is. Where the session bus or systemd does not answer, the job steps back where it is, the journal says why once a load, and a later look moves it once they answer.
  - A thread put ahead on purpose (a negative nice, a real-time policy) keeps its place.
  - It costs nothing at rest. The duty sleeps on a trigger on `/proc/pressure/cpu`, which wakes it only in a two-second window in which tasks waited for a CPU 10% of the time. Then it reads each process's `/proc/<pid>/stat` once: 18 ms for 2,400 processes on the P1 under load. Its own thread runs as a batch job too.
  - While a build runs it looks every two seconds. When the load is not a build (a game, a VM), a look finds no job, and the duty rests 4 s, then 8 at most, until the pressure drops. The trigger still wakes the duty during a rest, and the rest ends there if tasks have waited for a CPU since the last wake a quarter of the time more than that load made them wait over its last ten seconds: a build started during a game can end it. A load at 75% or more leaves no room to rise, and its rests are slept out. Measured on the P1 under a steady load that is not a build (eight threads at `SCHED_IDLE` on four CPUs), with every look counted as finding no job: in a minute at a CPU pressure of about 40%, 23 looks at every window against 7 with the pace; in a re-check over 30 s at an avg10 of 55 to 80%, 15 against 4. That is 3 to 4 times fewer looks. A look reads every process's `/proc/<pid>/stat` (27 ms for 3,500 processes then), while a wake during a rest reads only `/proc/pressure/cpu`. When the same threads started during a rest from a load at 3 to 9%, it ended 1.3 to 4.8 s after they did, in three runs.
  - The journal hears, at debug priority, the first process of each job that steps back, and how many stepped back once the load is over: two lines for a build. The duty connects to the session bus only at a look that finds a process with a job's name, and lets the connection go once the load is over. The pressure can drop for two windows in the middle of a build too (a long link, a configure step). The journal then hears the count so far, and the build's next step back starts a new one; nothing steps forward.
  - So a build steps back within about two seconds of filling the CPUs. When it starts during another load that a look found no job in, it can take up to the current rest (at most 8 s) and a window, or less once its pressure rises over that load. A compiler that lives less than that may end before it is found. A driver's are caught through the driver.
  - With the build stepped back from its start, the app in front's 99th percentile under it fell from 8.0 ms to 3.8 ms, and the build's CPU time did not change. That was measured with all the apps in one CPU group, where a nice level works. With each app its own group, only the move helps: the app in front's 99th percentile fell from 6.5 ms to 4.0 ms, its median from 1.5 to 0.7 ms, and a terminal's from 0.50 to 0.12 ms ("Each app its own CPU group" below). Both are the duty's best case: the measurements started the build stepped back rather than running the duty.
- **Nova's own background work runs in `background.slice`** (`nova-apps-autoupdate.service`, `nova-flatpak-gl.service`): its nice 19 counted only within its own service's group. `tests/unit/session/responsive.bats` checks that every user unit of Nova's with a positive nice level or the idle I/O class runs there.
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

## What was checked and left as it is

- **The shell's heavy helpers stay in the desktop's slice.** The screen recording (`gpu-screen-recorder`, which encodes on the graphics card) and Quick Look's decoders are started by the shell or Hyprland, so they run in `session.slice` with its weight of 1000, and the batch duty leaves them alone there. That is right for both: a recording must not drop frames to a build, and Quick Look's decoders are short (a page of a PDF in 0.12 to 0.14 s, a 24-megapixel photo in 0.4 s on the P1, below the duty's two-second window) and the user waits for each. The recording's finishing pass is another matter. It is `ffmpeg`, which copies the video and evens out the sound in about a second (1.3 s of CPU for 30 s of 2560x1600 at 60 fps on the P1), or, when the recording starts with warm-up packets, encodes the whole video again with libx264: 124 s of CPU for those 30 s (36 s on 4 threads), which in `session.slice` would come ahead of every app. It runs in a scope of its own in `background.slice` (`nova-capture-screenrecording`).
- **Batch jobs left out of the list:** `git pack-objects` runs under the name `git`, which is too broad to step back; `vipsthumbnail`, `pdftoppm` and `rsvg-convert` end well inside the two-second window.

## What could go further

- **The compositor at real-time priority** cut its 99th percentile from 3.0 ms to 0.11 ms in the VM. KWin does this, as `SCHED_RR` with the capability it is given. Hyprland has no such code: it would be a patch to Nova's Hyprland package plus `setcap cap_sys_nice` on its binary. rtkit cannot do it safely, because it needs an `RLIMIT_RTTIME` that kills a compositor busy for longer.
- **A shorter EEVDF slice for the compositor's thread** (`sched_setattr`'s runtime for a normal task) is not measured yet: `tools/latency-check cpu s1000 s1000+slice500`.
- **The duty itself in the VM.** The "batch" rows above are its best case. Running `nova-sessiond`'s `batch::run` in the guest would measure the time before it acts. The move itself is proved with a real user manager in `tests/unit/session/batch-move.bats`.
