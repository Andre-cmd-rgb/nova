#!/usr/bin/env bats

# Quick Look's plugins/preview/bin/thumb: a PNG made in nova-sandboxed of a
# file Qt does not show as it is. libvips draws an image there as
# Commons/picture-copy.sh has it draw one, two threads in 1 GiB of address
# space, with no core dump: it gets every picture picture-copy.sh refuses,
# the huge ones among them. nova-sandboxed is a stand-in that notes what it
# runs and the limits it runs under, as CI's container makes no user
# namespace for bubblewrap.

load ../test_helper

thumb=$REPO_ROOT/src/shell/plugins/preview/bin/thumb

setup() {
  setup_scratch
  cat >"$SCRATCH/sandboxed" <<STUB
#!/bin/bash
{ printf '%s ' "\$@"; awk '/^Max (core file size|address space)/ { printf "%s ", \$(NF-2) }' /proc/self/limits; echo; } >>"$SCRATCH/sandboxed.log"
shift 2
exec "\$@"
STUB
  chmod +x "$SCRATCH/sandboxed"
  export NOVA_SANDBOXED=$SCRATCH/sandboxed
}

teardown() {
  teardown_scratch
}

@test "Quick Look's picture of an image is drawn by vips with two threads in 1 GiB, and no core dump" {
  vips black "$SCRATCH/photo.tif" 3000 2000 2>/dev/null
  run "$thumb" image "$SCRATCH/photo.tif"
  [ "$status" -eq 0 ]
  [[ $output == "$XDG_RUNTIME_DIR"/nova/preview/*-image.png ]]
  [ "$(vipsheader -f width "$output") $(vipsheader -f height "$output")" = "2400 1600" ]
  [ "$(wc -l <"$SCRATCH/sandboxed.log")" -eq 1 ]
  [[ $(cat "$SCRATCH/sandboxed.log") == *" vipsthumbnail $SCRATCH/photo.tif --vips-concurrency=2 "* ]]
  # Core, then address space.
  [ "$(awk '{ print $(NF-1), $NF }' "$SCRATCH/sandboxed.log")" = "0 1073741824" ]
}
