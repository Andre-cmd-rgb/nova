#!/usr/bin/env bats

# packaging/limine-entry-tool/parallel-uki.patch builds every kernel's UKIs
# side by side in limine-mkinitcpio-install, which limine-update runs as root
# on every kernel change and in the installer's boot-loader step. Here the
# patch is applied to upstream's script at the commit the PKGBUILD pins (the
# fixture), and each run of the patched script is held against the same run
# of upstream's, with stand-ins for mkinitcpio, the entry tool, pacman and the
# entry tool's shell library: the same messages, the same images installed
# with the same calls in the same order, the same status, whichever build
# ends first, never more than two builds at once, and an interrupted run
# that stops as upstream's does. The script names its system paths
# outright, so each copy has them rewritten to the test's folders, and is
# refused if one is left.

load ../test_helper

STAND_INS=$BATS_TEST_DIRNAME/fixtures/limine-stand-ins
PATCH=$REPO_ROOT/packaging/limine-entry-tool/parallel-uki.patch

pinned_commit() { sed -n -E 's/^_commit=([0-9a-f]+).*/\1/p' "$REPO_ROOT/packaging/limine-entry-tool/PKGBUILD"; }

setup() {
  setup_scratch
  T=$SCRATCH/limine
  mkdir -p "$T/tmp" "$T/esp" "$T/modules" "$T/var"
  UPSTREAM=$BATS_TEST_DIRNAME/fixtures/limine-entry-tool-$(pinned_commit)/limine-mkinitcpio-install
  # This computer's two, linux-lts first, as /usr/lib/modules lists them.
  kernel 6.18.64-1-lts linux-lts
  kernel 7.2.11-arch-nova linux-nova
}

teardown() {
  local pid
  for pid in $(leftovers); do kill -KILL "$pid" 2>/dev/null || true; done
  teardown_scratch
}

kernel() { # version package: a kernel's module folder, the package owning it
  mkdir -p "$T/modules/$1"
  : >"$T/modules/$1/modules.builtin"
  echo "$2" >"$T/modules/$1/owner"
}

# A copy of the script, upstream's (serial) or patched (parallel), its system
# paths the test's; it prints the copy's path.
script() { # serial|parallel
  local copy=$T/$1.sh
  cp -- "$UPSTREAM" "$copy"
  if [[ $1 == parallel ]]; then
    patch -s "$copy" <"$PATCH" || return 1
  fi
  sed -i -e "s#/usr/lib/limine/limine-common-functions#$STAND_INS/limine-common-functions#" \
    -e "s#/tmp/limine-mkinitcpio\.#$T/tmp/limine-mkinitcpio.#g" \
    -e "s#/usr/bin/mkinitcpio#$STAND_INS/mkinitcpio#g" \
    -e "s#/usr/lib/modules/#$T/modules/#g" \
    -e "s#/var/lib/limine/#$T/var/#g" \
    -e "s#/usr/share/libalpm/scripts/#$STAND_INS/#g" "$copy"
  # Any other would be this computer's (the #! line and /dev/null aside).
  if sed -e 1d -e "s#$T#T#g; s#$STAND_INS#S#g; s#/dev/null##g" "$copy" |
    grep -nE '(^|[^[:alnum:]_.$/-])/(boot|dev|efi|etc|proc|run|sys|tmp|usr|var)([/ "]|$)' >&2; then
    echo "a system path is left in the copy of the script: the test would reach this computer" >&2
    return 1
  fi
  echo "$copy"
}

# What the run is given: a clean environment, Nova's layout (a fallback for
# linux-nova) unless the test says otherwise, and a changed file that is no
# kernel's on stdin, as pacman gives it for nova's initramfs hook: every
# kernel is built again.
ENV=(ENABLE_UKI=yes MKINITCPIO_FALLBACK=linux-nova CUSTOM_UKI_NAME=nova)
run_env() { env -i --default-signal PATH="$STAND_INS:/usr/bin:/bin" LANG=C LIMINE_TEST="$T" "${ENV[@]}" "$@"; }

# What a test sets up again before each run, both scripts' alike.
before_run() { :; }

# What the patched script's run alone is given (LIMINE_TEST_HOLD, which
# would hold upstream's, one build at a time, for nothing).
HELD=()

# The script run to its end. Its standard output and status in
# $T/<which>.out, its standard error in $T/<which>.err, the calls it made in
# $T/<which>.calls, the builds in $T/<which>.builds, with the test's folder
# and its random /tmp folder written the same in both.
run_script() { # serial|parallel [VAR=value...]
  local which=$1 copy status=0
  shift
  copy=$(script "$which")
  : >"$T/calls"
  : >"$T/builds"
  before_run
  [[ $which == serial ]] || set -- "$@" "${HELD[@]}"
  run_env "$@" bash "$copy" <<<usr/lib/initcpio/install/nova-blacklist >"$T/$which.out" 2>"$T/$which.err" || status=$?
  echo "status $status" >>"$T/$which.out"
  mv -- "$T/calls" "$T/$which.calls"
  mv -- "$T/builds" "$T/$which.builds"
  sed -i -E "s#$T#T#g; s#T/tmp/limine-mkinitcpio\.[A-Za-z0-9]+#TMP#g" "$T/$which.out" "$T/$which.err" "$T/$which.calls"
  # Every build has ended, and taken its folder, before the script does.
  [ -z "$(ls -A "$T/tmp")" ]
}

# Both scripts, the same run: the same output on each stream, status and
# calls, no image built by two at once, and two builds at a time at most.
same_as_upstream() { # [VAR=value...]
  run_script serial "$@"
  run_script parallel "$@"
  diff -u "$T/serial.out" "$T/parallel.out"
  diff -u "$T/serial.err" "$T/parallel.err"
  diff -u "$T/serial.calls" "$T/parallel.calls"
  one_build_an_image "$T/parallel.builds"
  [ "$(most_at_once "$T/parallel.builds")" -le 2 ]
}

# The builds each made, in no order.
builds() { grep '^start' "$T/$1.builds" | sort; }

# No image is built by two at once: they would write one file.
one_build_an_image() { # builds
  awk '$1 == "start" { if (open[$4]++) { print "built twice at once: " $4; bad = 1 } }
    $1 == "end" { open[$4]-- } END { exit bad }' "$1"
}

most_at_once() { awk '$1 == "start" { if (++n > m) m = n } $1 == "end" { n-- } END { print m + 0 }' "$1"; }

# A build that started after another ended first, and the next build took
# its place: its status was kept while the older one still ran, the case a
# status kept for the wrong build would show.
younger_ended_first() { # builds
  awk '$1 == "start" { if (freed) found = 1; freed = 0; order[$4] = ++n; open[$4] = 1 }
    $1 == "end" { delete open[$4]; freed = 0; for (o in open) if (order[o] < order[$4]) freed = 1 }
    END { exit !found }' "$1"
}

# The processes of the test's run still there: each has its LIMINE_TEST in
# its environment, which the test's own shell does not.
leftovers() {
  local environ pid
  while IFS= read -r environ; do
    pid=${environ#/proc/} pid=${pid%/environ}
    ! running "$pid" || echo "$pid"
  done < <(grep -lzxF "LIMINE_TEST=${T:-none}" /proc/[0-9]*/environ 2>/dev/null)
  return 0
}

# Each wait goes on the moment what it waits for is there; its time is a
# bound on a failure alone, which no check rests on: a loaded machine may
# take its time.
wait_until() { # seconds command...: until the command succeeds, or that long
  local tries=$(($1 * 20))
  shift
  until "$@"; do
    ((tries-- > 0)) || return 1
    sleep 0.05
  done
}

builds_started() { (($(grep -c '^start' "$T/builds") >= $1)); }
nothing_left() { [[ -z $(leftovers) ]]; }
# Every build that started has ended, each cut short, as mkinitcpio's
# stand-in notes it: none ran its time to the end.
all_stopped() {
  awk '$1 == "start" { n++ } $1 == "end" { n--; if ($5 != "stopped") ran = 1 } END { exit ran || n != 0 }' "$T/builds"
}

# The script as a terminal runs it: a process group of its own, which a
# Ctrl+C or a hang-up reaches whole, no signal ignored. Its builds take long
# enough to be stopped, and a while to clean up, as mkinitcpio removing a
# fallback's folder does. A shell around it, which the signal leaves alone,
# writes its status to $T/status as it ends; the group is in $T/group, the
# script's own process in $T/script.
start_script() { # serial|parallel
  local copy
  copy=$(script "$1")
  : >"$T/calls"
  : >"$T/builds"
  setsid -f env -i --default-signal PATH="$STAND_INS:/usr/bin:/bin" LANG=C LIMINE_TEST="$T" "${ENV[@]}" \
    LIMINE_TEST_TIME=30 LIMINE_TEST_FALLBACK_TIME=30 LIMINE_TEST_CLEANUP=0.3 \
    bash -c 'trap : INT TERM HUP; echo $$ >"$LIMINE_TEST/group"
      bash -c "echo \$\$ >\"\$LIMINE_TEST/script\"; exec bash \"\$0\"" "$1" \
        <<<usr/lib/initcpio/install/nova-blacklist >"$LIMINE_TEST/output" 2>&1
      echo $? >"$LIMINE_TEST/status"' _ "$copy" </dev/null >/dev/null 2>&1
}

# The run stopped by a signal while it builds, to its process group, or to
# the script alone: it ends by that signal, with nothing of it left running,
# its builds stopped, not run to their end (30 s each), the boot partition's
# lock let go, no folder left in /tmp and nothing installed.
stops_on() { # serial|parallel signal number [script]
  rm -f "$T/status" "$T/group" "$T/script"
  start_script "$1"
  # Upstream builds one at a time, the patched script two.
  wait_until 60 builds_started "$([[ $1 == serial ]] && echo 1 || echo 2)"
  if [[ ${4:-} == script ]]; then
    kill -s "$2" "$(<"$T/script")"
  else
    kill -s "$2" -- "-$(<"$T/group")"
  fi
  wait_until 60 test -s "$T/status"
  [ "$(<"$T/status")" -eq $((128 + $3)) ]
  if [[ $1 == parallel ]]; then
    # It waits for its builds to end: nothing is left as it ends.
    nothing_left
  else
    # Upstream's, ended by a TERM, does not wait for its build's clean-up.
    wait_until 30 nothing_left
  fi
  all_stopped
  flock -n "$T/boot-partition.lock" true
  [ -z "$(ls -A "$T/tmp")" ]
  [ ! -s "$T/calls" ]
}

@test "the fixture is upstream's script at the commit the PKGBUILD pins, and the patch applies to it" {
  [ -n "$(pinned_commit)" ]
  [ -f "$UPSTREAM" ]
  script parallel >/dev/null
  grep -q '^prebuild_ukis()' "$T/parallel.sh"
}

@test "the patched script names Nova as having changed it, and when" {
  script parallel >/dev/null
  grep -qE '^# Modified by Nova on [0-9]{4}-[0-9]{2}-[0-9]{2}: ' "$T/parallel.sh"
}

@test "Nova's layout, linux-nova with a fallback and linux-lts: as one built at a time" {
  same_as_upstream
  grep -qF -- '--add-uki linux-nova-fallback [image of 7.2.11-arch-nova fallback=1 cmdline=root=UUID=0000 rw quiet]' "$T/parallel.calls"
  grep -qF '==> WARNING: a warning for 7.2.11-arch-nova fallback=1' "$T/parallel.err"
  [ "$(grep -c -- --add-uki "$T/parallel.calls")" -eq 3 ]
  [ "$(most_at_once "$T/serial.builds")" -eq 1 ]
}

@test "a kernel whose image fails is skipped, as before, and its fallback goes unused" {
  same_as_upstream LIMINE_TEST_FAIL=7.2.11-arch-nova/0
  grep -qF 'ERROR: mkinitcpio failed for kernel 7.2.11-arch-nova, skipping.' "$T/parallel.err"
  # mkinitcpio's own error, on standard error as it was.
  grep -qF '==> ERROR: the build of 7.2.11-arch-nova failed' "$T/parallel.err"
  fails grep -q 'ERROR' "$T/parallel.out"
  fails grep -q -- '--add-uki linux-nova' "$T/parallel.calls"
  grep -q -- '--add-uki linux-lts ' "$T/parallel.calls"
}

@test "a fallback that fails: the kernel's image is installed, and the fallback's error shown" {
  same_as_upstream LIMINE_TEST_FAIL=7.2.11-arch-nova/1
  grep -q -- '--add-uki linux-nova \[' "$T/parallel.calls"
  fails grep -q -- '--add-uki linux-nova-fallback' "$T/parallel.calls"
}

@test "the other kernel's image fails: the rest as before" {
  same_as_upstream LIMINE_TEST_FAIL=6.18.64-1-lts/0
  fails grep -q -- '--add-uki linux-lts' "$T/parallel.calls"
  [ "$(grep -c -- --add-uki "$T/parallel.calls")" -eq 2 ]
}

@test "every kernel with a fallback, and with failures among them: as one built at a time" {
  same_as_upstream MKINITCPIO_FALLBACK=yes
  [ "$(grep -c -- --add-uki "$T/parallel.calls")" -eq 4 ]
  same_as_upstream MKINITCPIO_FALLBACK=yes LIMINE_TEST_FAIL="6.18.64-1-lts/0 7.2.11-arch-nova/1"
  [ "$(grep -c -- --add-uki "$T/parallel.calls")" -eq 1 ]
}

@test "no UKI, or no UEFI: an initramfs and a kernel entry as before, nothing built ahead" {
  same_as_upstream ENABLE_UKI=no
  grep -q -- '--add-kernel linux-nova vmlinuz \[image of 7.2.11-arch-nova fallback=1' "$T/parallel.calls"
  same_as_upstream LIMINE_TEST_UEFI=no
  grep -q -- '--add-kernel linux-lts vmlinuz' "$T/parallel.calls"
}

@test "old entries are cleaned up as before: a fallback no longer wanted, a kernel's old folder, removed kernels" {
  mkdir -p "$T/esp/EFI/Linux" "$T/esp/0123456789abcdef0123456789abcdef/linux-nova"
  : >"$T/esp/EFI/Linux/nova_linux-lts-fallback.efi"
  : >"$T/var/removed_kernels.list"
  same_as_upstream
  grep -qx -- '--remove-uki linux-lts-fallback --no-mutex --no-hooks --quiet' "$T/parallel.calls"
  grep -qx -- '--remove-kernel linux-nova --no-mutex --no-hooks --quiet' "$T/parallel.calls"
  grep -qx 'limine-mkinitcpio-remove post' "$T/parallel.calls"
}

# The patched script reads every command line before it starts the builds;
# one that changes by the image's turn has the image built again with it.
@test "a command line that changes while the script runs: the image is built again, with the new one" {
  before_run() {
    rm -f "$T/cmdline-linux-nova" "$T/on-install.done"
    printf '#!/bin/bash\necho changed >"%s/cmdline-linux-nova"\n' "$T" >"$T/on-install"
    chmod +x "$T/on-install"
  }
  same_as_upstream
  grep -qF -- '--add-uki linux-nova [image of 7.2.11-arch-nova fallback=0 cmdline=root=UUID=0000 rw changed]' "$T/parallel.calls"
  [ "$(grep -c '^start 7.2.11-arch-nova 0' "$T/parallel.builds")" -eq 2 ]
}

# The builds end in another order than they started: linux-lts's image,
# the first, ends after linux-nova's fallback, once the last build has
# started in that one's place, and some time after; with a fallback for
# every kernel, linux-lts's fallback so. The second build notes its start
# only after the first: started together, under load the second's process
# could note it first, and the first build was the younger. Each status is
# the one of its own image, so nothing is installed before its build has
# ended, and a failure is its own kernel's.
@test "a build that ends before one started earlier: as one built at a time" {
  local fail
  HELD=(LIMINE_TEST_HOLD=6.18.64-1-lts/0:3 LIMINE_TEST_AFTER=7.2.11-arch-nova/1:1)
  for fail in '' 7.2.11-arch-nova/1 6.18.64-1-lts/0; do
    same_as_upstream LIMINE_TEST_TIMES=6.18.64-1-lts/0=0.4 LIMINE_TEST_FAIL="$fail"
    younger_ended_first "$T/parallel.builds"
  done
  HELD=(LIMINE_TEST_HOLD=6.18.64-1-lts/1:4 LIMINE_TEST_AFTER=6.18.64-1-lts/0:1)
  same_as_upstream MKINITCPIO_FALLBACK=yes LIMINE_TEST_TIMES=6.18.64-1-lts/1=0.4
  younger_ended_first "$T/parallel.builds"
  [ "$(grep -c -- --add-uki "$T/parallel.calls")" -eq 4 ]
}

# Not seen on Arch, but the script allows it: two kernels' folders whose
# images have one name. Each image is built once at a time, and one built
# for the first folder's kernel is not installed for the second's.
@test "two module folders of one package: each built for its own kernel, as one built at a time" {
  kernel 7.2.10-arch-nova linux-nova
  same_as_upstream
  # The second folder's images, which would share files with the first's,
  # are built at their turn, as upstream builds them.
  [ "$(builds parallel)" = "$(builds serial)" ]
  same_as_upstream LIMINE_TEST_FAIL=7.2.10-arch-nova/0
  grep -qF -- '--add-uki linux-nova-fallback [image of 7.2.11-arch-nova fallback=1' "$T/parallel.calls"
  fails grep -q '7.2.10-arch-nova fallback=1' "$T/parallel.calls"
}

# linux-lts's fallback has its command line changed as its kernel's image
# is installed, while linux-nova's two are built: it is built again once
# one of them has ended, not as a third beside them.
@test "an image built again at its turn waits for a slot: two at a time still" {
  before_run() {
    rm -f "$T/cmdline-linux-lts-fallback" "$T/on-install.done"
    printf '#!/bin/bash\necho changed >"%s/cmdline-linux-lts-fallback"\n' "$T" >"$T/on-install"
    chmod +x "$T/on-install"
  }
  same_as_upstream MKINITCPIO_FALLBACK=yes LIMINE_TEST_TIME=0.3 LIMINE_TEST_FALLBACK_TIME=1
  grep -qF -- '--add-uki linux-lts-fallback [image of 6.18.64-1-lts fallback=1 cmdline=root=UUID=0000 rw changed]' "$T/parallel.calls"
  [ "$(grep -c '^start 6.18.64-1-lts 1' "$T/parallel.builds")" -eq 2 ]
}

# The third starts only once one of the first two has ended, the fourth
# once another has: their order is the script's, whatever the timing.
@test "two images are built at a time, never more, each kernel's fallback first" {
  run_script parallel MKINITCPIO_FALLBACK=yes LIMINE_TEST_TIME=0.4 LIMINE_TEST_FALLBACK_TIME=0.8
  [ "$(most_at_once "$T/parallel.builds")" -eq 2 ]
  [ "$(grep '^start' "$T/parallel.builds" | head -n 2 | cut -d' ' -f2,3 | sort | tr '\n' ,)" = "6.18.64-1-lts 0,6.18.64-1-lts 1," ]
  [ "$(grep '^start' "$T/parallel.builds" | tail -n 2 | cut -d' ' -f2,3 | tr '\n' ,)" = "7.2.11-arch-nova 1,7.2.11-arch-nova 0," ]
}

@test "Ctrl+C stops the builds, lets the lock go and leaves nothing, as one built at a time does" {
  stops_on serial INT 2
  stops_on parallel INT 2
}

@test "a TERM or a hang-up stops the builds, lets the lock go and leaves nothing, as one built at a time does" {
  local signal number
  for signal in TERM:15 HUP:1; do
    number=${signal#*:} signal=${signal%:*}
    for which in serial parallel; do
      stops_on "$which" "$signal" "$number"
    done
  done
}

# Upstream's, killed alone, leaves the build it waits for running.
@test "a TERM to the script alone, not its group, stops its builds too" {
  stops_on parallel TERM 15 script
}

# A pipe closed on the script (limine-update | head, or pacman gone): its
# builds, which write to their files, are stopped as a TERM stops them.
@test "a PIPE to the script alone stops its builds too" {
  stops_on parallel PIPE 13 script
}

# A death no trap sees: the builds run on to their end, but without the
# boot partition's lock, which the next run would wait for.
@test "a KILL to the script alone leaves its builds running, but not holding the lock" {
  rm -f "$T/status" "$T/script"
  start_script parallel
  wait_until 60 builds_started 2
  kill -s KILL "$(<"$T/script")"
  wait_until 60 test -s "$T/status"
  [ "$(<"$T/status")" -eq 137 ]
  [ -n "$(leftovers)" ]
  flock -n "$T/boot-partition.lock" true
}
