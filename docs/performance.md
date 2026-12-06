# Performance

This page covers how Nova keeps the desktop responsive while something heavy runs (a build, a video encode, a big copy), what was measured to choose each setting, which of CachyOS's tunings Nova takes and which it leaves, and what makes the terminal quicker.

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
| ananicy-cpp with its rules for thousands of programs | **Replaced** by the `batch-jobs` duty | Seventeen names instead of thousands, looked at only while something waits for a CPU, and nothing at rest. |
| BBRv3 | **Taken, as mainline BBR** | BBRv3 is a patch outside the kernel. Mainline BBR gave the numbers above. A download's pace is the server's, so only uploads change. |
| MGLRU `min_ttl_ms=1000` | **Left out** | It works through the kernel's OOM killer, which Nova moved away from: systemd-oomd ends a whole app instead (`data/systemd/oomd.conf.d/10-nova.conf`), after Hyprland once took a SIGBUS from a client the kernel killed. And it ended the thrash in only half the runs. |
| I/O schedulers (BFQ, ADIOS) and I/O weights | **Left out** | On NVMe the CPU, not the disk, is what makes the desktop wait. BFQ and blk-iocost cut a big write to a tenth for a shorter tail on saves. The user manager does not delegate the `io` controller either, so weights would need a system drop-in too. |
| A clang, ThinLTO and AutoFDO kernel | **Left out** | Not measured: one kernel build takes an hour of the heavy slot. CachyOS reports a few percent of throughput, while the lag here is a matter of scheduling. AutoFDO needs a profile per CPU family, and `nvidia-open-nova` would have to be built with the same clang. |
| x86-64-v3 packages | **The kernel only** (`-march=x86-64-v3`, already) | Rebuilding Arch's packages for v3 is a distribution's worth of work for a few percent in some programs, and nothing for lateness. |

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

## What could go further

- **The compositor at real-time priority** cut its 99th percentile from 3.0 ms to 0.11 ms in the VM. KWin does this, as `SCHED_RR` with the capability it is given. Hyprland has no such code: it would be a patch to Nova's Hyprland package plus `setcap cap_sys_nice` on its binary. rtkit cannot do it safely, because it needs an `RLIMIT_RTTIME` that kills a compositor busy for longer.
- **A shorter EEVDF slice for the compositor's thread** (`sched_setattr`'s runtime for a normal task) is not measured yet: `tools/latency-check cpu s1000 s1000+slice500`.
- **The shell's heavy helpers run with the desktop's weight.** The screen recording's `ffmpeg` (its encode and finishing pass) and Quick Look's decoders are started by the shell or Hyprland, so they run in `session.slice` with its weight of 1000, and the batch duty leaves them alone there. They should be started in `app.slice` or `background.slice` instead (`systemd-run --user --slice=…`).
- **The duty itself in the VM.** The "batch" rows above are its best case. Running `nova-sessiond`'s `batch::run` in the guest would measure the time before it acts.
