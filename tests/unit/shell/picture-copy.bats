#!/usr/bin/env bats

# nova-picture-copy (src/shell/pictures), the one copy of a picture another
# program names (Commons/Pictures.qml; notifications' files.sh, through
# Commons/picture-copy.sh's copy): a regular file alone,
# looked at without opening it and opened without waiting, 5 MiB at most
# read within 1 s, a copy taking its place only whole, the user's alone to
# read; a pipe, a link to one, a device, a file under a lease and a file too big
# get none, at once, and the jobs after them run. A copy is of a picture
# that names no other file: a PNG, a JPEG, a GIF, a WebP or an XPM as it
# is, anything else drawn as a PNG by librsvg from its standard input (an
# SVG, which Qt would let name a pipe), or none. A player's cover at an
# https address is fetched into such a copy, from an address on the
# internet alone, 1 MiB at most within 3 s, following no redirect, and not
# on a metered connection, nor one NetworkManager says nothing of: checked
# against a server of the test's own on 127.0.0.1, with a certificate of
# its own, which curl is told to trust (CURL_CA_BUNDLE) and the copier, a
# debug build alone, to take (NOVA_PICTURE_TEST_ADDRESS), and no network.
# How a header says a picture's size, and which addresses are on the
# internet, are the crate's own tests (cargo test -p nova-picture-copy).

load ../test_helper

setup_file() {
  if command -v cargo >/dev/null; then
    (cd "$REPO_ROOT" && cargo build --quiet --package nova-picture-copy)
  else
    # Without cargo, a nova-picture-copy left in target/ would be of other
    # code.
    export NOVA_PICTURE_COPY_UNBUILT=1
  fi
}

# The copier, a debug build: the one that takes the test's address.
copier=${CARGO_TARGET_DIR:-$REPO_ROOT/target}/debug/nova-picture-copy
# What files.sh sources, whose copy runs nova-picture-copy from PATH.
script=$REPO_ROOT/src/shell/Commons/picture-copy.sh

# A PNG of one pixel.
png='iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='
# An AVIF of 300 by 200, black with its left quarter white.
avif='AAAAHGZ0eXBhdmlmAAAAAG1pZjFhdmlmbWlhZgAAARdtZXRhAAAAAAAAACFoZGxyAAAAAAAAAABwaWN0AAAAAAAAAAAAAAAAAAAAADRpbG9jAAAAAERAAAIAAQAAAAABOwABAAAAAAAAAHUAAgAAAAABsAABAAAAAAAAAL4AAAA4aWluZgAAAAAAAgAAABVpbmZlAgAAAAABAABhdjAxAAAAABVpbmZlAgAAAQACAABFeGlmAAAAAA5waXRtAAAAAAABAAAAVmlwcnAAAAA4aXBjbwAAAAxhdjFDgQAMAAAAABRpc3BlAAAAAAAAASwAAADIAAAAEHBpeGkAAAAAAwgICAAAABZpcG1hAAAAAAAAAAEAAQOBAgMAAAAaaXJlZgAAAAAAAAAOY2RzYwACAAEAAQAAATttZGF0EgAKChgh5XjtEBDQaEAyZRoMR4eF3cAALBQIACOXvyyQq+2RoabMUWMtH59DjEZDSQq2eW1Vx3XxcXEhfmUSZ2AIl78skh46L/AcH5e/LJCr7ZGhpsxRYy0fn0OMRkNJCrZ5bVXHdfFxfgPIl78skh46L/FEAAAABkV4aWYAAElJKgAIAAAABgASAQMAAQAAAAEAAAAaAQUAAQAAAFYAAAAbAQUAAQAAAF4AAAAoAQMAAQAAAAIAAAATAgMAAQAAAAEAAABphwQAAQAAAGYAAAAAAAAAOGMAAOgDAAA4YwAA6AMAAAYAAJAHAAQAAAAwMjEwAZEHAAQAAAABAgMAAKAHAAQAAAAwMTAwAaADAAEAAAD//wAAAqAEAAEAAAAsAQAAA6AEAAEAAADIAAAAAAAAAA=='

teardown() {
  [[ -z ${server:-} ]] || kill "$server" 2>/dev/null || true
  [[ -z ${holder:-} ]] || kill "$holder" 2>/dev/null || true
  # A stand-in vips that ignores SIGTERM, left by a script that did not
  # end it.
  if [[ -s ${SCRATCH:-}/stuck ]] && grep -q vipsthumbnail "/proc/$(cat "$SCRATCH/stuck")/cmdline" 2>/dev/null; then
    kill -KILL "$(cat "$SCRATCH/stuck")" 2>/dev/null || true
  fi
  teardown_scratch
}

setup() {
  [[ -z ${NOVA_PICTURE_COPY_UNBUILT:-} ]] || needs "cargo, to build nova-picture-copy"
  setup_scratch
  local s=$SCRATCH/sent
  mkdir -p "$s" "$SCRATCH/icons" "$SCRATCH/out" "$SCRATCH/copier"
  # nova-picture-copy on PATH, as the shell has it in /usr/lib/nova/bin.
  ln -s "$copier" "$SCRATCH/copier/nova-picture-copy"
  export PATH=$SCRATCH/copier:$PATH
  base64 -d <<<"$png" >"$s/real.png"
  mkfifo "$s/pipe.png"
  ln -s "$s/pipe.png" "$s/link.png"
  { base64 -d <<<"$png"; head -c 5242881 /dev/zero; } | head -c 5242881 >"$s/big.png"
  { base64 -d <<<"$png"; head -c 5242880 /dev/zero; } | head -c 5242880 >"$s/most.png"
  # An SVG whose picture is the pipe, which Qt's SVG reader would open.
  printf '<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="16" height="16"><rect width="16" height="16" fill="red"/><image width="16" height="16" xlink:href="%s"/></svg>\n' \
    "$s/pipe.png" >"$s/naming.svg"
  # nova-sandboxed's stand-in, as CI's container makes no user namespace
  # for bubblewrap: it notes the command it is given and the limits it runs
  # under (file size, core, address space), then runs it as it is. The
  # sandbox itself is the last test's.
  cat >"$SCRATCH/sandboxed" <<STUB
#!/bin/bash
{ printf '%s ' "\$@"; awk '/^Max (file size|core file size|address space)/ { printf "%s ", \$(NF-2) }' /proc/self/limits; echo; } >>"$SCRATCH/sandboxed.log"
# The limits of the copier that ran it, its parent.
awk '/^Max (core file size|address space)/ { printf "%s ", \$(NF-2) } END { print "" }' /proc/\$PPID/limits >>"$SCRATCH/copier.limits"
shift 2
exec "\$@"
STUB
  chmod +x "$SCRATCH/sandboxed"
  export NOVA_SANDBOXED=$SCRATCH/sandboxed
}

# Whether <1> is a PNG, <2> px wide at most.
is_png() {
  [ "$(head -c 8 "$1" | od -An -tx1 | tr -d ' \n')" = 89504e470d0a1a0a ]
  (($(od -An -tu1 -j 16 -N 4 "$1" | awk '{ print $1 * 16777216 + $2 * 65536 + $3 * 256 + $4 }') <= ${2:-512}))
}

@test "a regular file that is a picture is copied, and a pipe, a link to one, a device, a file too big or none is not" {
  local s=$SCRATCH/sent o=$SCRATCH/out
  SECONDS=0
  run "$copier" file "$s/real.png" "$o/1" file "$s/pipe.png" "$o/2" file "$s/link.png" "$o/3" \
    file /dev/zero "$o/4" file "$s/big.png" "$o/5" file "$s/most.png" "$o/6" file "$s/gone.png" "$o/7"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' ok no no no no ok no)" ]
  # The pipe was never opened: no writer came, and nothing waited for one.
  ((SECONDS < 3))
  cmp "$o/1" "$s/real.png"
  [ "$(stat -c%s "$o/6")" -eq 5242880 ]
  # Nothing left of the jobs: no part of a copy, no folder of one.
  run ls -A "$o"
  [ "$output" = "$(printf '%s\n' 1 6)" ]
}

@test "hostile files get what any file gets: a sparse 10 GiB one none at once, a cut header no room, names with control characters their copy" {
  local s=$SCRATCH/sent o=$SCRATCH/out
  truncate -s 10G "$s/sparse.png"
  printf '\x89PNG\r\n\x1a\n' | dd of="$s/sparse.png" conv=notrunc status=none
  # Headers cut short: a PNG's signature without its IHDR, a JPEG's first
  # three bytes, a GIF's six.
  base64 -d <<<"$png" | head -c 12 >"$s/cut.png"
  printf '\xff\xd8\xff' >"$s/cut.jpg"
  printf 'GIF89a' >"$s/cut.gif"
  # A name and a copy's name with a line's end, a tab and a terminal's
  # escape in them, which no answer ever shows.
  local odd=$'odd\n\tname\e[2J.png'
  cp "$s/real.png" "$s/$odd"
  SECONDS=0
  run "$copier" file "$s/sparse.png" "$o/1" thumb 64 "$s/sparse.png" "$o/2" \
    file "$s/cut.png" "$o/3" room 64 file "$s/cut.png" "$o/4" thumb 64 "$s/cut.png" "$o/5" thumb 64 "$s/cut.jpg" "$o/6" \
    thumb 64 "$s/cut.gif" "$o/7" file "$s/$odd" "$o/$odd"
  [ "$status" -eq 0 ]
  # Kept as it is, a cut PNG is one Qt shows nothing of, as it would of a
  # whole one that is broken; for a room, or as a thumbnail, its size is
  # unknown and vips, which draws it, draws nothing.
  [ "$output" = "$(printf '%s\n' no no ok no no no no ok)" ]
  ((SECONDS < 5))
  cmp "$o/3" "$s/cut.png"
  cmp "$o/$odd" "$s/real.png"
  # Those two alone, and nothing left of the jobs.
  [ "$(find "$o" -mindepth 1 -printf x | wc -c)" -eq 2 ]
}

@test "a file swapped for a pipe as it is copied, again and again, is never opened as the pipe: each copy is the picture or none" {
  local s=$SCRATCH/sent o=$SCRATCH/out i jobs=()
  cp "$s/real.png" "$s/swap.png"
  # Its name taken by the picture, then by a pipe, over and over, as the
  # copier looks at it and opens what it looked at.
  (
    while :; do
      /usr/bin/ln -f "$s/real.png" "$s/swap.a"
      /usr/bin/mv -f "$s/swap.a" "$s/swap.png"
      /usr/bin/mkfifo "$s/swap.b"
      /usr/bin/mv -f "$s/swap.b" "$s/swap.png"
    done
  ) 2>/dev/null &
  holder=$!
  for ((i = 0; i < 200; i++)); do jobs+=(file "$s/swap.png" "$o/$i"); done
  SECONDS=0
  run timeout 30 "$copier" "${jobs[@]}"
  kill "$holder"
  wait "$holder" 2>/dev/null || true
  holder=''
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 200 ]
  ((SECONDS < 10))
  # Every answer is ok or no, and every copy the whole picture.
  [ -z "$(printf '%s\n' "${lines[@]}" | grep -vx -e ok -e no)" ]
  for ((i = 0; i < 200; i++)); do
    if [[ ${lines[i]} == ok ]]; then cmp "$o/$i" "$s/real.png"; else [ ! -e "$o/$i" ]; fi
  done
  # Nothing left of the jobs' folders.
  [ -z "$(find "$o" -name '.copy.*')" ]
}

@test "a copy is of what was opened, and nothing waits: a pipe with a writer, a device and a file under a lease get none" {
  local s=$SCRATCH/sent
  # A pipe with a writer, which an open would not wait on: looked at, it is
  # no regular file, and nothing reads it.
  exec 4<>"$s/pipe.png"
  printf 'PNG' >&4
  run timeout 10 "$copier" file "$s/pipe.png" "$SCRATCH/out/x" file /dev/zero "$SCRATCH/out/y" file /dev/null "$SCRATCH/out/n"
  [ "$output" = "$(printf '%s\n' no no no)" ]
  [ ! -e "$SCRATCH/out/x" ]
  [ ! -e "$SCRATCH/out/y" ]
  [ ! -e "$SCRATCH/out/n" ]
  run timeout 5 head -c 3 <&4
  exec 4<&-
  [ "$output" = PNG ]
  # A file another program holds a write lease on, which a plain open would
  # wait on for 45 s, the lease's break time.
  cp "$s/real.png" "$s/leased.png"
  python3 -I -c '
import fcntl, os, signal, sys, time
fd = os.open(sys.argv[1], os.O_RDWR)
fcntl.fcntl(fd, fcntl.F_SETLEASE, fcntl.F_WRLCK)
signal.signal(signal.SIGIO, lambda *a: None)
open(sys.argv[2], "w").close()
time.sleep(60)' "$s/leased.png" "$SCRATCH/held" &
  holder=$!
  local i
  for ((i = 0; i < 100; i++)); do
    [[ -e $SCRATCH/held ]] && break
    sleep 0.1
  done
  [ -e "$SCRATCH/held" ]
  local began=$EPOCHREALTIME
  run "$copier" file "$s/leased.png" "$SCRATCH/out/z" file "$s/real.png" "$SCRATCH/out/w"
  [ "$output" = "$(printf '%s\n' no ok)" ]
  # Refused at once, not at the end of the copy's second.
  (((${EPOCHREALTIME/./} - ${began/./}) / 1000 < 800))
  # A regular file, and the first of several that is one (an icon's: a
  # pipe of its name first, the picture with an ending after).
  mkdir "$SCRATCH/several"
  mkfifo "$SCRATCH/several/app"
  cp "$s/real.png" "$SCRATCH/several/app.png"
  run timeout 10 "$copier" icon "$SCRATCH/gone:$SCRATCH/several" app "$SCRATCH/out/v"
  [ "$output" = ok ]
  cmp "$SCRATCH/out/v" "$s/real.png"
  # The copy takes the place of what is where it goes whole: a link left
  # there is replaced, never followed.
  ln -s "$SCRATCH/elsewhere" "$SCRATCH/out/u"
  run "$copier" file "$s/real.png" "$SCRATCH/out/u"
  [ "$output" = ok ]
  [ ! -L "$SCRATCH/out/u" ]
  cmp "$SCRATCH/out/u" "$s/real.png"
  [ ! -e "$SCRATCH/elsewhere" ]
}

@test "an SVG is drawn as a PNG, never opening a file it names, and what is no picture gets no copy" {
  local s=$SCRATCH/sent o=$SCRATCH/out
  cp "$s/naming.svg" "$s/svg-named.png"
  gzip -c "$s/naming.svg" >"$s/naming.svgz"
  printf '<svg xmlns="http://www.w3.org/2000/svg" width="100000" height="50000"/>\n' >"$s/huge.svg"
  printf 'not a picture\n' >"$s/words.png"
  printf '/* XPM */\nstatic char *x[] = { "1 1 1 1", "a c #ff0000", "a" };\n' >"$s/old.xpm"
  SECONDS=0
  run "$copier" file "$s/naming.svg" "$o/1" file "$s/svg-named.png" "$o/2" file "$s/naming.svgz" "$o/3" \
    file "$s/huge.svg" "$o/4" file "$s/words.png" "$o/5" file "$s/old.xpm" "$o/6"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' ok ok ok ok no ok)" ]
  # The pipe was never opened: rsvg-convert would have waited on it.
  ((SECONDS < 3))
  is_png "$o/1"
  is_png "$o/2"
  is_png "$o/3"
  is_png "$o/4"
  cmp "$o/6" "$s/old.xpm"
  [ "$(bash -c 'source "$1"; picture_type "$2"' _ "$script" "$o/6")" = xpm ]
}

# A PNG of noise, <2> by <3>, at <1>: as big as its pixels, 3 bytes each.
noise() {
  python3 -I -c '
import os, struct, sys, zlib
w, h = int(sys.argv[2]), int(sys.argv[3])
def chunk(kind, data): return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
rows = b"".join(b"\0" + os.urandom(w * 3) for _ in range(h))
open(sys.argv[1], "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows, 0)) + chunk(b"IEND", b""))' "$@"
}

# A PNG at <1> that says it is 16000 by 16000, in 70 bytes.
huge() {
  python3 -I -c '
import struct, sys, zlib
def chunk(kind, data): return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
open(sys.argv[1], "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 16000, 16000, 8, 0, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(b"\0" * 64)) + chunk(b"IEND", b""))' "$1"
}

# <1>'s width and height, a PNG's, by its header.
png_size() {
  od -An -tu1 -j 16 -N 8 "$1" | awk '{ print $1 * 16777216 + $2 * 65536 + $3 * 256 + $4, $5 * 16777216 + $6 * 65536 + $7 * 256 + $8 }'
}

@test "a thumbnail is kept as it is when small, drawn smaller when not, and a pipe, an SVG's pipe or a file past 64 MiB gets none" {
  local s=$SCRATCH/sent o=$SCRATCH/out
  noise "$s/photo.png" 600 400
  noise "$s/wide.png" 300 100
  cp "$s/naming.svg" "$s/drawn.png"
  truncate -s 67108865 "$s/huge.png"
  printf '\x89PNG\r\n\x1a\n' | dd of="$s/huge.png" conv=notrunc status=none
  SECONDS=0
  run "$copier" thumb 64 "$s/real.png" "$o/1" thumb 64 "$s/photo.png" "$o/2" thumb 64 "$s/naming.svg" "$o/3" \
    thumb 64 "$s/drawn.png" "$o/4" thumb 64 "$s/pipe.png" "$o/5" thumb 64 "$s/link.png" "$o/6" thumb 64 "$s/huge.png" "$o/7" \
    thumb 1000 "$s/photo.png" "$o/8" thumb 0 "$s/real.png" "$o/9" thumb 5000 "$s/real.png" "$o/10" thumb x "$s/real.png" "$o/11"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' ok ok ok ok no no no ok no no no)" ]
  # The pipe was never opened, nor the one the SVG names.
  ((SECONDS < 5))
  # A small picture as it is; a photo of 720 KB drawn 64 px wide, at its
  # proportions; an SVG, whatever its name, drawn as a PNG; the photo kept
  # as it is where a thumbnail of 1000 px would be bigger.
  cmp "$o/1" "$s/real.png"
  [ "$(png_size "$o/2")" = "64 43" ]
  is_png "$o/3" 64
  is_png "$o/4" 64
  cmp "$o/8" "$s/photo.png"
  run ls -A "$o"
  [ "$output" = "$(printf '%s\n' 1 2 3 4 8)" ]
}

@test "Quick Look's copy of a picture up to twice its room a side is the picture itself, and one past that is drawn" {
  local s=$SCRATCH/sent o=$SCRATCH/out
  # 6.3 MB, past the 5 MiB a file job keeps, and 2.1 megapixels: under 4
  # times a room of 750 px squared, where Qt decodes it at the room's size
  # sooner than vips would draw it, so it is kept as it is. A room of 700
  # px is smaller: drawn, by vips in the sandbox.
  noise "$s/photo.png" 1500 1400
  run "$copier" thumb 750 "$s/photo.png" "$o/1" thumb 700 "$s/photo.png" "$o/2"
  [ "$output" = "$(printf '%s\n' ok ok)" ]
  cmp "$o/1" "$s/photo.png"
  [ "$(png_size "$o/2")" = "700 653" ]
  [ "$(cut -d' ' -f3 "$SCRATCH/sandboxed.log")" = vipsthumbnail ]
}

@test "a picture for a room is kept by its pixels, as a thumbnail is: a file's, an app's icon's, one copied as files.sh copies" {
  local s=$SCRATCH/sent o=$SCRATCH/out i=$SCRATCH/icons
  # 600 by 400, 720 KB: past twice a room of 64 px a side, and under the 5
  # MiB a file job reads. And a bomb of a few hundred bytes.
  noise "$s/photo.png" 600 400
  cp "$s/photo.png" "$i/app.png"
  python3 -I -c '
import struct, sys, zlib
def chunk(kind, data): return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
open(sys.argv[1], "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 100000, 100000, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(b"\0" * 300)) + chunk(b"IEND", b""))' "$s/bomb.png"
  run "$copier" room 64 file "$s/photo.png" "$o/1" room 64 file "$s/real.png" "$o/2" room 64 file "$s/bomb.png" "$o/3" \
    room 64 file "$s/naming.svg" "$o/4" room 64 icon "$i" app "$o/5" room 300 file "$s/photo.png" "$o/6" \
    room 0 file "$s/real.png" "$o/7" room 4097 file "$s/real.png" "$o/8" room x icon "$i" app "$o/9"
  [ "$output" = "$(printf '%s\n' ok ok no ok ok ok no no no)" ]
  # Drawn by vips no larger than the room; a pixel as it is; an SVG drawn
  # at the room's size; the photo as it is in a room of 300 px.
  [ "$(png_size "$o/1")" = "64 43" ]
  cmp "$o/2" "$s/real.png"
  is_png "$o/4" 64
  [ "$(png_size "$o/5")" = "64 43" ]
  cmp "$o/6" "$s/photo.png"
  # The room is the next job's alone: the job after it has none.
  run "$copier" room 64 file "$s/photo.png" "$o/10" file "$s/photo.png" "$o/11"
  [ "$output" = "$(printf '%s\n' ok ok)" ]
  [ "$(png_size "$o/10")" = "64 43" ]
  cmp "$o/11" "$s/photo.png"
  # Sourced, as files.sh copies a notification's picture.
  run bash -c 'source "$1"; copy "$2" "$3" 64 && copy "$4" "$5" 64' _ "$script" "$s/photo.png" "$o/12" "$s/bomb.png" "$o/13"
  [ "$status" -eq 1 ]
  [ "$(png_size "$o/12")" = "64 43" ]
  [ ! -e "$o/13" ]
}

@test "a picture is kept as it is by its pixels, not its bytes: an 8000 by 8000 PNG of 186 KB is drawn" {
  local s=$SCRATCH/sent o=$SCRATCH/out
  # Black, 192 MB decoded and 186 KB as it is: Qt decoded it whole, 300 ms
  # a thumbnail, where it was kept for its few bytes.
  python3 -I -c '
import struct, sys, zlib
w = h = 8000
def chunk(kind, data): return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
pack = zlib.compressobj(9)
row = b"\0" * (1 + 3 * w)
data = b"".join(pack.compress(row) for _ in range(h)) + pack.flush()
open(sys.argv[1], "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", data) + chunk(b"IEND", b""))' "$s/black.png"
  (($(stat -c%s "$s/black.png") < 200000))
  run "$copier" thumb 1000 "$s/black.png" "$o/1"
  [ "$output" = ok ]
  [ "$(png_size "$o/1")" = "1000 1000" ]
  run cmp -s "$o/1" "$s/black.png"
  [ "$status" -ne 0 ]
}

@test "a picture that says it is past 16384 by 16384 pixels is refused at once, by its header, and nothing decodes it" {
  local s=$SCRATCH/sent o=$SCRATCH/out started took
  # A few hundred bytes each: a PNG that says it is 100000 px a side, a
  # BMP 70000 and a JPEG 65500, each a bomb of billions of pixels.
  python3 -I -c '
import struct, sys, zlib
def chunk(kind, data): return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
d = sys.argv[1]
open(d + "/bomb.png", "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 100000, 100000, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(b"\0" * 300)) + chunk(b"IEND", b""))
open(d + "/bomb.bmp", "wb").write(b"BM" + struct.pack("<IHHI", 300, 0, 0, 54) + struct.pack("<IiiHHIIiiII", 40, 70000, 70000, 1, 24, 0, 0, 2835, 2835, 0, 0) + b"\0" * 246)
open(d + "/bomb.jpg", "wb").write(b"\xff\xd8\xff\xe0" + struct.pack(">H", 16) + b"JFIF\0\x01\x01\0\0\x01\0\x01\0\0" + b"\xff\xc0" + struct.pack(">HBHHB", 17, 8, 65500, 65500, 3) + b"\x01\x11\0\x02\x11\0\x03\x11\0" + b"\0" * 200 + b"\xff\xd9")' "$s"
  started=$(date +%s%N)
  run "$copier" thumb 64 "$s/bomb.png" "$o/1" thumb 64 "$s/bomb.bmp" "$o/2" thumb 64 "$s/bomb.jpg" "$o/3"
  took=$((($(date +%s%N) - started) / 1000000))
  [ "$output" = "$(printf '%s\n' no no no)" ]
  ((took < 1500))
  [ ! -e "$SCRATCH/sandboxed.log" ]
}

@test "a JPEG whose header a walker would misread is drawn, not kept: libjpeg skips FF 00, which hides a frame in a segment" {
  local s=$SCRATCH/sent o=$SCRATCH/out
  # SOI, then FF 00, which a walker of segments takes for a marker with a
  # length, and libjpeg for a byte it skips: past it, libjpeg finds a frame
  # of 20000 by 20000; the walker, a segment on, one of 8 by 8. And the
  # same 8 by 8 alone, and a JPEG vips made, as they are.
  python3 -I -c '
import struct, sys
def seg(marker, data): return b"\xff" + bytes([marker]) + struct.pack(">H", len(data) + 2) + data
def body(w, h):
    b = seg(0xDB, b"\x00" + b"\x01" * 64) + seg(0xC0, struct.pack(">BHHB", 8, h, w, 1) + b"\x01\x11\x00")
    b += seg(0xC4, b"\x00" + bytes([1] + [0] * 15) + b"\x00") + seg(0xC4, b"\x10" + bytes([1] + [0] * 15) + b"\x00")
    return b + seg(0xDA, b"\x01\x01\x00\x00\x3f\x00") + b"\x00" * 64 + b"\xff\xd9"
hidden = body(20000, 20000)
open(sys.argv[1] + "/desync.jpg", "wb").write(b"\xff\xd8\xff\x00" + struct.pack(">H", len(hidden) + 2) + hidden + body(8, 8))
open(sys.argv[1] + "/small.jpg", "wb").write(b"\xff\xd8" + body(8, 8))' "$s"
  vips black "$s/made.jpg" 40 30 2>/dev/null
  run "$copier" thumb 64 "$s/desync.jpg" "$o/1" thumb 64 "$s/small.jpg" "$o/2" thumb 64 "$s/made.jpg" "$o/3"
  run cmp -s "$o/1" "$s/desync.jpg"
  [ "$status" -ne 0 ]
  cmp "$o/2" "$s/small.jpg"
  cmp "$o/3" "$s/made.jpg"
  # It went to vips, in the sandbox; the others to nothing.
  [ "$(wc -l <"$SCRATCH/sandboxed.log")" -eq 1 ]
}

@test "a GIF whose frame is past its screen is drawn, not kept: Qt decodes a frame whole, the screen its header says or not" {
  local s=$SCRATCH/sent o=$SCRATCH/out
  # A screen of 16 by 16, its one frame 20000 by 20000 (35 bytes: a 1 MB
  # one took Qt 4.1 s); another whose frame of 16 by 16 starts a pixel in;
  # and one vips made, as it is.
  python3 -I -c '
import struct, sys
def gif(fw, fh, x):
    g = b"GIF89a" + struct.pack("<HHBBB", 16, 16, 0x80, 0, 0) + b"\x00\x00\x00\xff\xff\xff"
    return g + b"\x2c" + struct.pack("<HHHHB", x, 0, fw, fh, 0) + b"\x02" + b"\x02\x4c\x01\x00" + b"\x3b"
open(sys.argv[1] + "/past.gif", "wb").write(gif(20000, 20000, 0))
open(sys.argv[1] + "/moved.gif", "wb").write(gif(16, 16, 1))' "$s"
  vips black "$s/made.gif" 40 30 2>/dev/null
  run "$copier" thumb 64 "$s/past.gif" "$o/1" thumb 64 "$s/moved.gif" "$o/2" thumb 64 "$s/made.gif" "$o/3"
  run cmp -s "$o/1" "$s/past.gif"
  [ "$status" -ne 0 ]
  run cmp -s "$o/2" "$s/moved.gif"
  [ "$status" -ne 0 ]
  cmp "$o/3" "$s/made.gif"
  # The two went to vips, in the sandbox; the one vips made to nothing.
  [ "$(wc -l <"$SCRATCH/sandboxed.log")" -eq 2 ]
}

@test "an XPM's size is read from its first quoted string, as Qt reads it, not from the array's" {
  local s=$SCRATCH/sent o=$SCRATCH/out
  # Qt takes 4000 by 4000 from the string before the array; the array's
  # first string says 1 by 1. Its pixels are not there, and vips reads no
  # XPM: past twice the room, it gets none.
  printf '/* XPM */\nstatic char *s = "4000 4000 1 1";\nstatic char *x[] = {\n"1 1 1 1",\n"1 c #ff0000",\n"1"};\n' >"$s/first.xpm"
  printf '/* XPM */\nstatic char *x[] = { "1 1 1 1", "a c #ff0000", "a" };\n' >"$s/old.xpm"
  run "$copier" thumb 64 "$s/first.xpm" "$o/1" thumb 64 "$s/old.xpm" "$o/2"
  [ "$output" = "$(printf '%s\n' no ok)" ]
  cmp "$o/2" "$s/old.xpm"
}

@test "a BMP past twice its room goes to vips, which draws it where it has a reader for one; a small one is kept as it is" {
  local s=$SCRATCH/sent o=$SCRATCH/out
  # 800 by 600, 1.4 MB, and 100 by 100, 30 KB. vips reads a BMP through
  # ImageMagick alone, which Nova does not install: there, it gets none.
  python3 -I -c '
import struct, sys
for name, w, h in (("big", 800, 600), ("small", 100, 100)):
    row = (w * 3 + 3) // 4 * 4
    data = b"\x80" * row * h
    open("%s/%s.bmp" % (sys.argv[1], name), "wb").write(b"BM" + struct.pack("<IHHI", 54 + len(data), 0, 0, 54) + struct.pack("<IiiHHIIiiII", 40, w, h, 1, 24, 0, len(data), 2835, 2835, 0, 0) + data)' "$s"
  run "$copier" thumb 64 "$s/big.bmp" "$o/1" thumb 64 "$s/small.bmp" "$o/2"
  if vipsheader "$s/big.bmp" >/dev/null 2>&1; then
    [ "$output" = "$(printf '%s\n' ok ok)" ]
    [ "$(png_size "$o/1")" = "64 48" ]
  else
    [ "$output" = "$(printf '%s\n' no ok)" ]
  fi
  cmp "$o/2" "$s/small.bmp"
  # The big one went to vipsthumbnail, in the sandbox, as the job's own
  # copy of it; the small one to nothing.
  [ "$(wc -l <"$SCRATCH/sandboxed.log")" -eq 1 ]
  [[ $(cut -d' ' -f1,3,4 "$SCRATCH/sandboxed.log") =~ ^$o/\.copy\.[A-Za-z0-9]+/read\ vipsthumbnail\ $o/\.copy\.[A-Za-z0-9]+/read$ ]]
}

@test "an AVIF gets a thumbnail, drawn by vips, as a HEIC would" {
  local s=$SCRATCH/sent o=$SCRATCH/out
  vips -l foreign 2>/dev/null | grep -q '(heifload)' || needs libheif
  base64 -d <<<"$avif" >"$s/photo.avif"
  run "$copier" thumb 64 "$s/photo.avif" "$o/1" thumb 1000 "$s/photo.avif" "$o/2"
  [ "$output" = "$(printf '%s\n' ok ok)" ]
  # Never kept as it is, whatever its size: Qt may read no AVIF.
  [ "$(png_size "$o/1")" = "64 43" ]
  [ "$(png_size "$o/2")" = "300 200" ]
}

@test "a thumbnail drawn smaller is turned as the camera says" {
  local s=$SCRATCH/sent o=$SCRATCH/out turn
  # A JPEG of 400 by 200, black with its left quarter white, said by its
  # EXIF to be turned (1 as it is, 3 upside down, 6 a quarter clockwise, 8
  # a quarter back), past twice 64 px a side so that it is drawn, by vips.
  (cd "$s" && vips black black.v 400 200 --bands 3 && vips draw_rect black.v 255 0 0 100 200 --fill && vips copy black.v plain.jpg) 2>/dev/null
  python3 -I -c '
import struct, sys
plain = open(sys.argv[1] + "/plain.jpg", "rb").read()
for turn in (1, 3, 6, 8):
    tiff = b"II*\x00\x08\x00\x00\x00" + struct.pack("<H", 1) + struct.pack("<HHIHH", 0x0112, 3, 1, turn, 0) + b"\x00" * 4
    app1 = b"Exif\x00\x00" + tiff
    with open("%s/turned-%d.jpg" % (sys.argv[1], turn), "wb") as out:
        out.write(plain[:2] + b"\xff\xe1" + struct.pack(">H", len(app1) + 2) + app1 + plain[2:] + b"\x00" * 300000)
' "$s"
  # Each says it is 400 by 200, past its EXIF: in a room of 200 px, 4 times
  # whose square it is under, kept as it is.
  for turn in 1 3 6 8; do
    run "$copier" thumb 200 "$s/turned-$turn.jpg" "$o/kept-$turn"
    [ "$output" = ok ]
    cmp "$o/kept-$turn" "$s/turned-$turn.jpg"
  done
  for turn in 1 3 6 8; do
    run "$copier" thumb 64 "$s/turned-$turn.jpg" "$o/$turn"
    [ "$output" = ok ]
  done
  [ "$(png_size "$o/1") $(png_size "$o/3") $(png_size "$o/6") $(png_size "$o/8")" = "64 32 64 32 32 64 32 64" ]
  # Where the white quarter is: left, right, top, bottom.
  white() { vips getpoint "$1" "$2" "$3" 2>/dev/null | awk '{ print ($1 > 200) ? "white" : "black" }'; }
  [ "$(white "$o/1" 4 16) $(white "$o/1" 60 16)" = "white black" ]
  [ "$(white "$o/3" 4 16) $(white "$o/3" 60 16)" = "black white" ]
  [ "$(white "$o/6" 16 4) $(white "$o/6" 16 60)" = "white black" ]
  [ "$(white "$o/8" 16 4) $(white "$o/8" 16 60)" = "black white" ]
}

@test "the copies are the user's alone to read, of a file all may read and of a key through a link" {
  local s=$SCRATCH/sent o=$SCRATCH/out
  chmod 644 "$s/real.png"
  cp "$s/real.png" "$s/key"
  chmod 600 "$s/key"
  ln -s "$s/key" "$s/key.png"
  rmdir "$o"
  run bash -c 'umask 022; "$@"' _ "$copier" clear "$o" file "$s/real.png" "$o/1" file "$s/key.png" "$o/2" file "$s/naming.svg" "$o/3"
  [ "$output" = "$(printf '%s\n' ok ok ok)" ]
  [ "$(stat -c %a "$o" "$o/1" "$o/2" "$o/3" | paste -sd ' ')" = "700 600 600 600" ]
  # Sourced, as files.sh does, under the caller's umask.
  run bash -c 'umask 022; source "$1"; copy "$2" "$3"' _ "$script" "$s/real.png" "$o/4"
  [ "$status" -eq 0 ]
  [ "$(stat -c %a "$o/4")" = 600 ]
}

@test "an app's icon is found in its folders as Quickshell looks, by a plain name alone" {
  local i=$SCRATCH/icons o=$SCRATCH/out
  cp "$SCRATCH/sent/real.png" "$i/app"
  cp "$SCRATCH/sent/naming.svg" "$i/other.svg"
  mkfifo "$i/piped.png"
  cp "$SCRATCH/sent/real.png" "$i/piped.svg"
  cp "$SCRATCH/sent/real.png" "$SCRATCH/sent/escape.png"
  run "$copier" icon "/nowhere:$i" app "$o/1" icon "$i" other "$o/2" icon "$i" piped "$o/3" \
    icon "$i" ../sent/escape "$o/4" icon "relative:$i" missing "$o/5"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' ok ok ok no no)" ]
  cmp "$o/1" "$i/app"
  is_png "$o/2"
  cmp "$o/3" "$i/piped.svg"
}

@test "the first run empties the folder, and a copy no longer kept goes" {
  local o=$SCRATCH/out
  printf 'old' >"$o/9"
  mkdir "$o/.copy.left"
  printf 'old' >"$o/.copy.left/read"
  run "$copier" clear "$o" file "$SCRATCH/sent/real.png" "$o/1" drop "$o/1"
  [ "$status" -eq 0 ]
  [ "$output" = ok ]
  run ls -A "$o"
  [ "$output" = "" ]
}

@test "files.sh copies a notification's pictures with it" {
  run grep -c 'Commons/picture-copy.sh' "$REPO_ROOT/src/shell/plugins/notifications/files.sh"
  [ "$output" -ge 1 ]
  run bash -c 'source "$1"; declare -F copy picture_type' _ "$script"
  [ "$status" -eq 0 ]
}

@test "files.sh keeps a notification's picture by its pixels, for a toast's room of 256 px" {
  local n=$SCRATCH/notifications s=$SCRATCH/sent
  # 1200 by 800, 2.9 MB: past twice the room a side, and under 5 MiB.
  noise "$s/photo.png" 1200 800
  run bash "$REPO_ROOT/src/shell/plugins/notifications/files.sh" show "$n" "$n/images" 1-2.json '{}' \
    "$s/photo.png" "$n/images/1-2-image" "$s/real.png" "$n/images/1-2-appIcon"
  [ "$output" = "$(printf '%s\n' "ok $n/images/1-2-image" "ok $n/images/1-2-appIcon")" ]
  [ "$(png_size "$n/images/1-2-image")" = "256 171" ]
  cmp "$n/images/1-2-appIcon" "$s/real.png"
}

@test "files.sh's sweep leaves a notification's copies the user's alone, each a picture that names no file" {
  local n=$SCRATCH/notifications
  local i=$n/images
  mkdir -p "$n/history" "$i/.copy.left"
  chmod 755 "$i"
  cp "$SCRATCH/sent/real.png" "$i/1-2-image"
  chmod 644 "$i/1-2-image"
  # Kept by a Nova before: an SVG as it was sent, and a copy cut short.
  cp "$SCRATCH/sent/naming.svg" "$i/1-2-appIcon"
  printf 'x' >"$i/.copy.left/read"
  printf 'x' >"$i/1-2-image.tmp"
  printf '{}\n' >"$n/1-2.json"
  run bash "$REPO_ROOT/src/shell/plugins/notifications/files.sh" sweep "$n" "$n/history" "$i" ""
  [ "$status" -eq 0 ]
  [ "$(ls -A "$i")" = 1-2-image ]
  [ "$(stat -c %a "$i" "$i/1-2-image" | paste -sd ' ')" = "700 600" ]
}

# A server on 127.0.0.1, https on $https and plain http on $http, with a
# certificate of its own: a picture (/good.png), a photo of 600 by 400
# (/photo.png), an SVG naming a pipe (/naming.svg), a redirect to the picture by https (/moved), by http
# (/to-http) and to a file:// (/to-file), a picture that says it is 1.5 MiB
# (/big) and one that says nothing of its size and goes on (/endless, 64
# MiB of chunks, unless the client lets go first, which the server notes),
# a page that is no picture (/page), one that starts a picture and then
# waits 10 s (/slow), and a 404 (/gone). Every answer says its length or
# comes in chunks: a body that ends with the connection is one that TLS
# says was cut short. The machine's own network has no say: no proxy, and
# busctl a stand-in that says the connection is not metered.
serve() {
  local s=$SCRATCH/server
  mkdir -p "$s"
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 1 -subj /CN=127.0.0.1 \
    -addext subjectAltName=IP:127.0.0.1 -keyout "$s/key.pem" -out "$s/cert.pem" 2>/dev/null
  base64 -d <<<"$png" >"$s/good.png"
  noise "$s/photo.png" 600 400
  cp "$SCRATCH/sent/naming.svg" "$s/naming.svg"
  cat >"$s/server.py" <<'PY'
import http.server, os, ssl, sys, threading, time

folder = sys.argv[1]
png = open(os.path.join(folder, "good.png"), "rb").read()
photo = open(os.path.join(folder, "photo.png"), "rb").read()
svg = open(os.path.join(folder, "naming.svg"), "rb").read()

def note(line):
    with open(os.path.join(folder, "asked"), "a") as log:
        log.write(line + "\n")

class Answer(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        note(self.path)

    def send(self, code, body=b"", headers=(), length=None):
        self.send_response(code)
        for name, value in headers:
            self.send_header(name, value)
        self.send_header("Content-Length", str(len(body) if length is None else length))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/good.png":
            self.send(200, png, [("Content-Type", "image/png")])
        elif self.path == "/photo.png":
            self.send(200, photo, [("Content-Type", "image/png")])
        elif self.path == "/naming.svg":
            self.send(200, svg, [("Content-Type", "image/svg+xml")])
        elif self.path == "/moved":
            self.send(302, png, [("Location", "/good.png")])
        elif self.path == "/to-http":
            self.send(302, headers=[("Location", "http://127.0.0.1:%d/good.png" % plain.server_address[1])])
        elif self.path == "/to-file":
            self.send(302, headers=[("Location", "file://" + os.path.join(folder, "good.png"))])
        elif self.path == "/big":
            self.send(200, png + b"\0" * (3 << 19), [("Content-Type", "image/png")])
        elif self.path == "/endless":
            self.send_response(200)
            self.send_header("Content-Type", "image/png")
            self.send_header("Transfer-Encoding", "chunked")
            self.end_headers()
            try:
                for chunk in [png] + [b"\0" * 65536] * 1024:
                    self.wfile.write(b"%x\r\n%s\r\n" % (len(chunk), chunk))
                self.wfile.write(b"0\r\n\r\n")
                note("/endless sent whole")
            except OSError:
                note("/endless let go")
        elif self.path == "/page":
            self.send(200, b"<html>not a picture</html>", [("Content-Type", "image/png")])
        elif self.path == "/slow":
            self.send(200, png[:8], [("Content-Type", "image/png")], length=len(png))
            self.wfile.flush()
            time.sleep(10)
            self.wfile.write(png[8:])
        else:
            self.send(404)

class Server(http.server.ThreadingHTTPServer):
    daemon_threads = True

secure = Server(("127.0.0.1", 0), Answer)
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(os.path.join(folder, "cert.pem"), os.path.join(folder, "key.pem"))
secure.socket = context.wrap_socket(secure.socket, server_side=True)
plain = Server(("127.0.0.1", 0), Answer)
threading.Thread(target=plain.serve_forever, daemon=True).start()
with open(os.path.join(folder, "ports.tmp"), "w") as ports:
    ports.write("%d %d\n" % (secure.server_address[1], plain.server_address[1]))
os.rename(os.path.join(folder, "ports.tmp"), os.path.join(folder, "ports"))
secure.serve_forever()
PY
  python3 -I "$s/server.py" "$s" &
  server=$!
  local i
  for ((i = 0; i < 100; i++)); do
    [[ -f $s/ports ]] && break
    sleep 0.1
  done
  read -r https http <"$s/ports"
  export CURL_CA_BUNDLE=$s/cert.pem NOVA_PICTURE_TEST_ADDRESS=127.0.0.1
  export DBUS_SYSTEM_BUS_ADDRESS=unix:path=/nonexistent/nova-test-system-bus
  mkdir -p "$SCRATCH/bin"
  printf '#!/bin/sh\necho "u 2"\n' >"$SCRATCH/bin/busctl"
  chmod +x "$SCRATCH/bin/busctl"
  export PATH=$SCRATCH/bin:$PATH
  unset https_proxy HTTPS_PROXY http_proxy HTTP_PROXY all_proxy ALL_PROXY
}

# How many times the server was asked for <path>.
asked() {
  [[ -f $SCRATCH/server/asked ]] || { echo 0; return; }
  grep -cx -- "$1" "$SCRATCH/server/asked" || true
}

@test "a cover at an https address is fetched into a copy of its own, when it is a picture, following no redirect" {
  serve
  local u=https://127.0.0.1:$https o=$SCRATCH/out
  run bash -c 'umask 022; "$@"' _ "$copier" web "$u/good.png" "$o/1" web "$u/naming.svg" "$o/2" \
    web "$u/moved" "$o/3" web "http://127.0.0.1:$http/good.png" "$o/4" web "$u/to-http" "$o/5" web "$u/to-file" "$o/6" \
    web "$u/page" "$o/7" web "$u/gone" "$o/8" web "file://$SCRATCH/server/good.png" "$o/9" \
    web "https://user@127.0.0.1:$https/good.png" "$o/10"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' ok ok no no no no no no no no)" ]
  cmp "$o/1" "$SCRATCH/server/good.png"
  is_png "$o/2"
  [ "$(stat -c %a "$o/1" "$o/2" | paste -sd ' ')" = "600 600" ]
  run ls -A "$o"
  [ "$output" = "$(printf '%s\n' 1 2)" ]
  # The picture was asked for once, by https: no redirect was followed to
  # it, by https or by http, and the address by http never asked.
  [ "$(asked /good.png)" -eq 1 ]
  [ "$(asked /moved)" -eq 1 ]
}

@test "a cover fetched for a room is kept by its pixels, as a thumbnail is" {
  serve
  local u=https://127.0.0.1:$https o=$SCRATCH/out
  run "$copier" room 64 web "$u/photo.png" "$o/1" room 64 web "$u/good.png" "$o/2" room 32 web "$u/naming.svg" "$o/3" \
    web "$u/photo.png" "$o/4" room 0 web "$u/good.png" "$o/5"
  [ "$output" = "$(printf '%s\n' ok ok ok ok no)" ]
  [ "$(png_size "$o/1")" = "64 43" ]
  cmp "$o/2" "$SCRATCH/server/good.png"
  is_png "$o/3" 32
  cmp "$o/4" "$SCRATCH/server/photo.png"
}

@test "a cover bigger than 1 MiB is refused, said or not, and one that does not come within 3 s" {
  serve
  local u=https://127.0.0.1:$https o=$SCRATCH/out began took
  run "$copier" web "$u/big" "$o/1" web "$u/endless" "$o/2"
  [ "$output" = "$(printf '%s\n' no no)" ]
  # curl let go of the endless one at 1 MiB: it never read the 64 MiB.
  [ "$(asked '/endless let go')" -eq 1 ]
  began=$EPOCHREALTIME
  run "$copier" web "$u/slow" "$o/3" web "$u/good.png" "$o/4"
  took=$(((${EPOCHREALTIME/./} - ${began/./}) / 1000))
  [ "$output" = "$(printf '%s\n' no ok)" ]
  # Cut at 3 s, not at the 10 s the server would take.
  ((took >= 2900 && took < 6000))
  run ls -A "$o"
  [ "$output" = 4 ]
}

@test "a cover is not fetched from this computer's own address, nor on a metered connection" {
  serve
  local o=$SCRATCH/out
  # Without the test's word, its own server is this computer's.
  run env -u NOVA_PICTURE_TEST_ADDRESS "$copier" web "https://127.0.0.1:$https/good.png" "$o/1" \
    web "https://localhost:$https/good.png" "$o/2" web "https://[::1]:$https/good.png" "$o/3"
  [ "$output" = "$(printf '%s\n' no no no)" ]
  # NetworkManager says the connection is metered, or says nothing.
  printf '#!/bin/sh\necho "u 1"\n' >"$SCRATCH/bin/busctl"
  run "$copier" web "https://127.0.0.1:$https/good.png" "$o/4"
  [ "$output" = no ]
  printf '#!/bin/sh\nexit 1\n' >"$SCRATCH/bin/busctl"
  run "$copier" web "https://127.0.0.1:$https/good.png" "$o/5"
  [ "$output" = no ]
  [ "$(asked /good.png)" -eq 0 ]
  # The test's word is taken by a debug build alone, never by the release
  # build the package installs: the crate's tests pin that
  # (the_tests_address_is_never_taken_by_a_release_build).
  run ls -A "$o"
  [ "$output" = "" ]
}

@test "the copier, librsvg and vips read and draw with their memory capped, and dump no core" {
  local s=$SCRATCH/sent o=$SCRATCH/out cmd
  # Stand-ins that note the limits they run under, then run the real one.
  mkdir -p "$SCRATCH/bin"
  for cmd in rsvg-convert; do
    cat >"$SCRATCH/bin/$cmd" <<STUB
#!/bin/sh
{ printf '%s ' $cmd; awk '/^Max (core file size|address space)/ { printf "%s ", \$(NF-2) }' /proc/self/limits; echo; } >>"$SCRATCH/limits"
exec /usr/bin/$cmd "\$@"
STUB
    chmod +x "$SCRATCH/bin/$cmd"
  done
  noise "$s/photo.png" 600 400
  # An SVG whose pattern, drawn, would take some 3 GB.
  printf '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 1" width="512" height="512"><pattern id="p" patternUnits="userSpaceOnUse" width="60" height="60"><rect width="60" height="60" fill="red"/></pattern><rect width="1" height="1" fill="url(#p)"/></svg>\n' >"$s/pattern.svg"
  run env PATH="$SCRATCH/bin:$PATH" "$copier" file "$s/real.png" "$o/1" file "$s/naming.svg" "$o/2" thumb 64 "$s/photo.png" "$o/3" \
    file "$s/pattern.svg" "$o/4"
  [ "$output" = "$(printf '%s\n' ok ok ok no)" ]
  # Every run of each was capped: the copier, which reads and checks each
  # picture, at 256 MiB, librsvg at 1 GiB, and vips's sandbox at 1 GiB, its
  # files at 64 MiB.
  run sort -u "$SCRATCH/limits"
  [ "$output" = 'rsvg-convert 0 1073741824 ' ]
  run sort -u "$SCRATCH/copier.limits"
  [ "$output" = '0 268435456 ' ]
  # vips once, librsvg twice, each in the sandbox.
  [ "$(wc -l <"$SCRATCH/sandboxed.log")" -eq 3 ]
  [ "$(awk '{ print $(NF-2), $(NF-1), $NF }' "$SCRATCH/sandboxed.log" | sort -u)" = "67108864 0 1073741824" ]
}

@test "librsvg draws in the sandbox too, and what it draws is taken only at the size asked for" {
  local s=$SCRATCH/sent o=$SCRATCH/out
  run "$copier" file "$s/naming.svg" "$o/1" thumb 64 "$s/naming.svg" "$o/2"
  [ "$output" = "$(printf '%s\n' ok ok)" ]
  is_png "$o/1"
  is_png "$o/2" 64
  # Each from the job's own copy, which it sees alone, and a folder of its
  # own beside it.
  [ "$(wc -l <"$SCRATCH/sandboxed.log")" -eq 2 ]
  [ "$(grep -cE "^$o/\.copy\.[A-Za-z0-9]+/read $o/\.copy\.[A-Za-z0-9]+/drawn rsvg-convert " "$SCRATCH/sandboxed.log")" -eq 2 ]
  # librsvg as one a crafted SVG took over: it prints a PNG of 16000 by
  # 16000, which Qt would decode up to its own cap.
  huge "$s/huge.png"
  mkdir -p "$SCRATCH/bin"
  printf '#!/bin/sh\nexec /usr/bin/cat %q\n' "$s/huge.png" >"$SCRATCH/bin/rsvg-convert"
  chmod +x "$SCRATCH/bin/rsvg-convert"
  run env PATH="$SCRATCH/bin:$PATH" "$copier" file "$s/naming.svg" "$o/3" thumb 64 "$s/naming.svg" "$o/4"
  [ "$output" = "$(printf '%s\n' no no)" ]
  [ "$(ls -A "$o")" = "$(printf '%s\n' 1 2)" ]
}

@test "a cover is fetched past any proxy, straight from the address looked up" {
  serve
  # A proxy that is not there: curl, sent to it, would get no cover, and a
  # proxy that is would be sent the host's name to look up as it pleases.
  run env https_proxy=http://127.0.0.1:1 HTTPS_PROXY=http://127.0.0.1:1 ALL_PROXY=http://127.0.0.1:1 all_proxy=http://127.0.0.1:1 \
    "$copier" web "https://127.0.0.1:$https/good.png" "$SCRATCH/out/1"
  [ "$output" = ok ]
  [ "$(asked /good.png)" -eq 1 ]
}

@test "a decoder that will not end when told is killed at its time, with what it started" {
  local s=$SCRATCH/sent o=$SCRATCH/out pid
  mkdir -p "$SCRATCH/bin"
  # librsvg as one that ignores SIGTERM, and starts a process of its own.
  printf '#!/bin/sh\ntrap "" TERM\necho $$ >>"%s"\n/usr/bin/sleep 30 &\necho $! >>"%s"\nwhile :; do /usr/bin/sleep 1; done\n' \
    "$SCRATCH/decoders" "$SCRATCH/decoders" >"$SCRATCH/bin/rsvg-convert"
  chmod +x "$SCRATCH/bin/rsvg-convert"
  SECONDS=0
  run timeout -k 1 20 env PATH="$SCRATCH/bin:$PATH" "$copier" file "$s/naming.svg" "$o/1" file "$s/real.png" "$o/2"
  [ "$output" = "$(printf '%s\n' no ok)" ]
  ((SECONDS < 5))
  # Neither the decoder nor the sleep it started is left (gone, or dead and
  # not yet reaped).
  [ "$(wc -l <"$SCRATCH/decoders")" -eq 2 ]
  while read -r pid; do
    [[ ! -e /proc/$pid/stat || $(awk '{ print $3 }' "/proc/$pid/stat" 2>/dev/null) == Z ]] || { kill -KILL "$pid"; false; }
  done <"$SCRATCH/decoders"
}

@test "what vips leaves is taken only as a PNG of the room's size, made within 3 s: a link, an SVG, a huge PNG or a vips that hangs get none" {
  local s=$SCRATCH/sent o=$SCRATCH/out mode began took
  mkdir -p "$SCRATCH/bin"
  noise "$s/photo.png" 600 400
  huge "$s/huge.png"
  # vipsthumbnail as one a crafted picture took over, writing to its last
  # argument (-o): a link to a picture of one pixel elsewhere, an SVG
  # that names a pipe, the huge PNG, or nothing, ignoring SIGTERM.
  cat >"$SCRATCH/bin/vipsthumbnail" <<STUB
#!/bin/bash
out=\${*: -1}
case \$(/usr/bin/cat "$SCRATCH/mode") in
  link) /usr/bin/ln -s "$s/real.png" "\$out" ;;
  svg) /usr/bin/cp "$s/naming.svg" "\$out" ;;
  huge) /usr/bin/cp "$s/huge.png" "\$out" ;;
  stuck)
    # Noted, for teardown to end by its PID should it outlive the script,
    # and holding none of the test's output open.
    echo \$\$ >"$SCRATCH/stuck"
    exec >/dev/null 2>&1
    trap '' TERM
    while :; do /usr/bin/sleep 1; done
    ;;
esac
STUB
  chmod +x "$SCRATCH/bin/vipsthumbnail"
  for mode in link svg huge stuck; do
    echo "$mode" >"$SCRATCH/mode"
    began=$EPOCHREALTIME
    run timeout -k 1 10 env PATH="$SCRATCH/bin:$PATH" "$copier" thumb 64 "$s/photo.png" "$o/$mode"
    took=$(((${EPOCHREALTIME/./} - ${began/./}) / 1000))
    echo "$mode: $output in $took ms"
    [ "$output" = no ]
    ((took < 5000))
  done
  # Nothing kept, and the link's picture where it was.
  [ "$(ls -A "$o")" = "" ]
  cmp "$s/real.png" <(base64 -d <<<"$png")
}

@test "vips's sandbox reads no other file of the user's and reaches no network: a stand-in vips tries both" {
  local s=$SCRATCH/sent o=$SCRATCH/out sandbox=$REPO_ROOT/src/cli/bin/nova-sandboxed port home='' dir key
  # Skipped only where bubblewrap makes no namespace at all (CI's
  # container): any other failure of the sandbox fails the test.
  bwrap --unshare-user --ro-bind / / /usr/bin/true 2>/dev/null || skip "no user namespaces here to make a sandbox in"
  # The file of the user's it tries to read is outside /tmp, which the
  # sandbox always covers with a /tmp of its own: a key in a home, which
  # each view of this computer below has (a folder in memory over the first
  # of these that holds neither the tree nor the scratch, whose /tmp they
  # are in where a package is built), and a sandbox that let the home in
  # would show.
  for dir in /home /srv /mnt /opt; do
    if [[ -d $dir && $REPO_ROOT/ != "$dir"/* && $SCRATCH/ != "$dir"/* ]]; then home=$dir; break; fi
  done
  [[ -n $home ]] || { echo "no folder outside /tmp here to hold the key: the test would prove nothing" >&2; return 1; }
  key=$home/key
  echo secret >"$SCRATCH/key"
  mkdir "$SCRATCH/drawn"
  "$sandbox" "$s/real.png" "$SCRATCH/drawn" /usr/bin/true
  # A server on 127.0.0.1 that notes each connection.
  python3 -I -c '
import socket, sys
s = socket.socket()
s.bind(("127.0.0.1", 0))
s.listen()
print(s.getsockname()[1], flush=True)
while True:
    c, _ = s.accept()
    open(sys.argv[1], "a").write("connected\n")
    c.close()
' "$SCRATCH/connected" >"$SCRATCH/port" &
  server=$!
  for _ in $(seq 50); do [ -s "$SCRATCH/port" ] && break; sleep 0.1; done
  port=$(cat "$SCRATCH/port")
  # A vipsthumbnail that reads the key and connects to the server, notes
  # which it could where it may write its note (outside the sandbox), and
  # draws a picture of 7 by 5, which a real one would not, only when it
  # could do neither.
  cat >"$SCRATCH/vipsthumbnail" <<STUB
#!/usr/bin/bash
read=no net=no
/usr/bin/cat "$key" >/dev/null 2>&1 && read=yes
(exec 3<>/dev/tcp/127.0.0.1/$port) 2>/dev/null && net=yes
echo "read=\$read net=\$net" >>"$SCRATCH/tried" 2>/dev/null
[[ \$read == no && \$net == no ]] || exit 3
exec /usr/bin/vips black "\${@: -1}" 7 5
STUB
  chmod +x "$SCRATCH/vipsthumbnail"
  # Each shows it as /usr/bin/vipsthumbnail, and the key in the home, in a
  # view of this computer of its own (bubblewrap): run in the sandbox, and,
  # to show it tries, run outside one.
  printf '#!/bin/bash\nexec bwrap --dev-bind / / --tmpfs %q --ro-bind %q %q --ro-bind %q /usr/bin/vipsthumbnail -- %q "$@"\n' \
    "$home" "$SCRATCH/key" "$key" "$SCRATCH/vipsthumbnail" "$sandbox" >"$SCRATCH/in-sandbox"
  printf '#!/bin/bash\nshift 2\nexec bwrap --dev-bind / / --tmpfs %q --ro-bind %q %q --ro-bind %q /usr/bin/vipsthumbnail -- "$@"\n' \
    "$home" "$SCRATCH/key" "$key" "$SCRATCH/vipsthumbnail" >"$SCRATCH/outside"
  chmod +x "$SCRATCH/in-sandbox" "$SCRATCH/outside"
  noise "$s/photo.png" 600 400
  run env NOVA_SANDBOXED="$SCRATCH/outside" "$copier" thumb 64 "$s/photo.png" "$o/1"
  [ "$output" = no ]
  [ "$(cat "$SCRATCH/tried")" = "read=yes net=yes" ]
  [ "$(cat "$SCRATCH/connected")" = connected ]
  : >"$SCRATCH/connected"
  run env NOVA_SANDBOXED="$SCRATCH/in-sandbox" "$copier" thumb 64 "$s/photo.png" "$o/2"
  [ "$output" = ok ]
  [ "$(png_size "$o/2")" = "7 5" ]
  [ ! -s "$SCRATCH/connected" ]
}
