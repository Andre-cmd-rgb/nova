#!/usr/bin/env bats

# linux-nova's release, the name the kernel gives itself (uname -r, its
# /usr/lib/modules folder), and what reads it.

load ../test_helper

setup() { setup_scratch; }

teardown() { teardown_scratch; }

# What must tell two builds of one release apart (the same package version
# put in again from a build made by hand) reads the build line of the kernel
# image: one function, in three files that cannot share one (the restart's
# helper, nova update's root half, which may run beside an older or newer
# helper, and the upgrade test's probe, which runs on the release before
# too).
@test "the build line of a kernel image is read by one function, alike in each file that reads it" {
  local file copy first=''
  for file in src/cli/bin/nova-system-restart-needed src/cli/bin/nova-update-apply tests/install/upgrade-probe; do
    copy=$(sed -n '/^image_build() {/,/^}/p' "$REPO_ROOT/$file")
    [ -n "$copy" ]
    [ -n "$first" ] || first=$copy
    [ "$copy" = "$first" ] || { echo "$file: image_build differs"; false; }
  done
  # It reads the line `file` reads, from a stand-in image and from none.
  # shellcheck source=/dev/null
  source <(printf '%s\n' "$first")
  bzimage "$SCRATCH/vmlinuz" '7.3.6-arch-nova (linux-nova@archlinux) #1 SMP PREEMPT_DYNAMIC Thu, 03 Dec 2026 10:00:00 +0000'
  [ "$(image_build "$SCRATCH/vmlinuz")" = '7.3.6-arch-nova (linux-nova@archlinux) #1 SMP PREEMPT_DYNAMIC Thu, 03 Dec 2026 10:00:00 +0000' ]
  write_file "$SCRATCH/other" 'MZ not a bzImage'
  fails image_build "$SCRATCH/other"
  fails image_build "$SCRATCH/missing"
}
