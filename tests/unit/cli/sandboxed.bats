#!/usr/bin/env bats

# nova-sandboxed <file> <folder> <command>: a decoder run on a file from
# outside, where a crafted file that takes it over can do little. It gets
# none of its caller's open files but stdin, stdout and stderr; it can write
# to its folder and to a /tmp of 256 MiB at most, a folder in memory its
# memory cap does not count, and to nothing else. The decoders it runs
# still draw: vips, and librsvg from its standard input. The sandbox needs
# user namespaces, which CI's container does not make: there these skip.

load ../test_helper

sandbox=$REPO_ROOT/src/cli/bin/nova-sandboxed

setup() {
  setup_scratch
  bwrap --unshare-user --ro-bind / / /usr/bin/true 2>/dev/null || skip "no user namespaces here to make a sandbox in"
  mkdir "$SCRATCH/folder"
  printf 'picture' >"$SCRATCH/file"
}

teardown() {
  teardown_scratch
}

@test "the command gets none of its caller's open files but stdin, stdout and stderr" {
  echo secret >"$SCRATCH/key"
  : >"$SCRATCH/written"
  # A key the caller has open to read as fd 7 and 200, and a file to write
  # as fd 9: inside, none is there.
  run bash -c 'exec 7<"$1" 200<"$1" 9>"$2"; shift 2; "$@"' _ "$SCRATCH/key" "$SCRATCH/written" \
    "$sandbox" "$SCRATCH/file" "$SCRATCH/folder" /usr/bin/bash -c 'cat <&7; cat <&200; echo leaked >&9; echo said'
  [ "$status" -eq 0 ]
  [[ $output != *secret* ]]
  [[ $output == *said ]]
  [ ! -s "$SCRATCH/written" ]
}

@test "it writes to its folder and its /tmp alone, and its /tmp holds 256 MiB at most" {
  run "$sandbox" "$SCRATCH/file" "$SCRATCH/folder" /usr/bin/bash -c '
    for target in / /usr /etc /tmp "$1"; do
      if (: >"${target%/}/written") 2>/dev/null; then echo "$target yes"; else echo "$target no"; fi
    done
    (head -c 300000000 /dev/zero >/tmp/big) 2>/dev/null && echo "300 MB in /tmp" || true
    stat -f -c "%b %S" /tmp' _ "$SCRATCH/folder"
  [ "$status" -eq 0 ]
  [ "$(head -n 5 <<<"$output")" = "$(printf '%s\n' '/ no' '/usr no' '/etc no' '/tmp yes' "$SCRATCH/folder yes")" ]
  [[ $output != *"300 MB in /tmp"* ]]
  read -r blocks size < <(tail -n 1 <<<"$output")
  ((blocks * size <= 268435456))
  [ -e "$SCRATCH/folder/written" ]
}

@test "the decoders it runs still draw: vips a picture, librsvg an SVG from its standard input" {
  vips black "$SCRATCH/photo.png" 300 200 2>/dev/null
  run "$sandbox" "$SCRATCH/photo.png" "$SCRATCH/folder" vipsthumbnail "$SCRATCH/photo.png" --vips-concurrency=2 --size 64x64 \
    -o "$SCRATCH/folder/thumb.png"
  [ "$status" -eq 0 ]
  [ "$(vipsheader -f width "$SCRATCH/folder/thumb.png") $(vipsheader -f height "$SCRATCH/folder/thumb.png")" = "64 43" ]
  printf '<svg xmlns="http://www.w3.org/2000/svg" width="32" height="16"><rect width="32" height="16" fill="red"/></svg>\n' \
    >"$SCRATCH/drawing.svg"
  "$sandbox" "$SCRATCH/drawing.svg" "$SCRATCH/folder" rsvg-convert --format png <"$SCRATCH/drawing.svg" >"$SCRATCH/drawing.png"
  [ "$(vipsheader -f width "$SCRATCH/drawing.png") $(vipsheader -f height "$SCRATCH/drawing.png")" = "32 16" ]
}
