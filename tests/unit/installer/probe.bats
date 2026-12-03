#!/usr/bin/env bats

# The install probe's memory budgets are the 4 GB test machine's: judged
# there, only said on a computer with more; and what the kernel keeps aside
# is judged against the reserve at rest, not while the full one is held.
load ../test_helper

setup() { setup_scratch; }
teardown() { teardown_scratch; }

probe_says() { # memtotal-kb function args...: the probe's lines, then its failures
  local memtotal=$1
  shift
  bash -c 'source "$1"; memtotal_kb=$2; shift 2; "$@"; echo "failures ${probe_failures:-0}"' _ \
    "$REPO_ROOT/tests/install/probe" "$memtotal" "$@"
}

@test "the probe judges a memory budget on the 4 GB test machine" {
  run probe_says 3900000 within_budget "the computer at rest" 1244 1100
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "probe: FAIL the computer at rest fits its memory budget (1244 of 1100 MB)" ]
  [ "${lines[-1]}" = "failures 1" ]
  run probe_says 3900000 within_budget "the computer at rest" 842 1100
  [ "${lines[0]}" = "probe: ok   the computer at rest fits its memory budget (842 of 1100 MB)" ]
  [ "${lines[-1]}" = "failures 0" ]
}

@test "the probe only says a memory figure on a computer with more than 4 GB" {
  run probe_says 32000000 within_budget "the computer at rest" 1244 1100
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "probe:      the computer at rest: 1244 MB (its budget, 1100 MB, is the 4 GB test machine's)" ]
  [ "${lines[-1]}" = "failures 0" ]
}

@test "what the kernel keeps aside is judged at rest, and only said with the full reserve held" {
  run probe_says 32000000 kept_aside 950 20 20
  [ "${lines[0]}" = "probe: FAIL the kernel keeps aside no more than its setting allows (950 of 900 MB)" ]
  [ "${lines[-1]}" = "failures 1" ]
  run probe_says 32000000 kept_aside 1700 125 20
  [ "${lines[0]}" = "probe:      the kernel keeps aside 1700 MB, the full reserve held (vm.watermark_scale_factor 125, at rest 20)" ]
  [ "${lines[-1]}" = "failures 0" ]
}

# A machine for the kernel's checks: its processor's flags, Nova's hook
# against linux-nova and the program it runs, nova update's check of the
# boot entries (passing unless $ENTRIES_WRONG), and pacman's answers
# ($RUNNING owns the running kernel; linux-lts installed, and linux-nova
# where $NOVA_INSTALLED says so).
kernel_machine() { # flags
  local root=$SCRATCH/root
  mkdir -p "$root/proc" "$root/usr/share/libalpm/hooks" "$root/usr/lib/nova/bin" "$SCRATCH/bin"
  printf 'processor\t: 0\nflags\t\t: %s\n' "$1" >"$root/proc/cpuinfo"
  cp "$REPO_ROOT/data/boot/hooks/00-nova-cpu-check.hook" "$root/usr/share/libalpm/hooks/"
  cp "$REPO_ROOT/data/boot/bin/nova-boot-cpu-check" "$root/usr/lib/nova/bin/"
  printf '#!/bin/bash\n[[ $* == --check-boot && -z ${ENTRIES_WRONG:-} ]]\n' >"$root/usr/lib/nova/bin/nova-update-apply"
  chmod +x "$root/usr/lib/nova/bin/nova-update-apply"
  printf '#!/bin/bash\ncase "$*" in -Qqo*) echo "$RUNNING" ;; "-Q linux-lts") ;; *) [[ -n ${NOVA_INSTALLED:-} ]] ;; esac\n' >"$SCRATCH/bin/pacman"
  printf '#!/bin/bash\necho 6.18.1-arch1-1\n' >"$SCRATCH/bin/uname"
  chmod +x "$SCRATCH/bin/pacman" "$SCRATCH/bin/uname"
  export PATH="$SCRATCH/bin:$PATH" NOVA_CPUINFO="$root/proc/cpuinfo"
}

V2='fpu sse sse2 ssse3 sse4_1 sse4_2 popcnt aes pclmulqdq cx16 lahf_lm'
V3="$V2 avx avx2 bmi1 bmi2 f16c fma abm movbe xsave"

@test "the kernel: linux-nova on a processor with x86-64-v3, linux-lts beside it" {
  kernel_machine "$V3"
  RUNNING=linux-nova run probe_says 3900000 kernel_checks "$SCRATCH/root"
  [ "${lines[0]}" = "probe: ok   linux-nova runs, on a processor with x86-64-v3 (running: linux-nova)" ]
  [ "${lines[1]}" = "probe: ok   linux-lts is installed beside it, the kernel to fall back on" ]
  [ "${lines[2]}" = "probe: ok   every kernel installed has a boot entry of its own" ]
  [ "${lines[-1]}" = "failures 0" ]
  RUNNING=linux run probe_says 3900000 kernel_checks "$SCRATCH/root"
  [ "${lines[0]}" = "probe: FAIL linux-nova runs, on a processor with x86-64-v3 (running: linux)" ]
}

@test "the kernel: Arch's own on a processor without x86-64-v3, where Nova's hook refuses linux-nova" {
  kernel_machine "$V2"
  RUNNING=linux run probe_says 3900000 kernel_checks "$SCRATCH/root"
  [ "${lines[0]}" = "probe: ok   Arch's kernel runs, on a processor without x86-64-v3 (running: linux)" ]
  [ "${lines[1]}" = "probe: ok   linux-nova is not installed" ]
  [ "${lines[2]}" = "probe: ok   and pacman's hook refuses it here (00-nova-cpu-check.hook)" ]
  [ "${lines[-1]}" = "failures 0" ]
  # linux-nova put in anyway, a hook that lets it through, a kernel without its entry.
  NOVA_INSTALLED=1 RUNNING=linux-nova run probe_says 3900000 kernel_checks "$SCRATCH/root"
  [ "${lines[0]}" = "probe: FAIL Arch's kernel runs, on a processor without x86-64-v3 (running: linux-nova)" ]
  [[ $output == *"probe: FAIL linux-nova is not installed"* ]]
  printf '#!/bin/bash\nexit 0\n' >"$SCRATCH/root/usr/lib/nova/bin/nova-boot-cpu-check"
  ENTRIES_WRONG=1 RUNNING=linux run probe_says 3900000 kernel_checks "$SCRATCH/root"
  [[ $output == *"probe: FAIL and pacman's hook refuses it here"* ]]
  [[ $output == *"probe: FAIL every kernel installed has a boot entry of its own"* ]]
  [ "${lines[-1]}" = "failures 1" ]
}
