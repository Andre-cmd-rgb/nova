#!/bin/bash
# picture-copy.sh <job>...: pictures another program names, copied where the
# shell may load them (Commons/Pictures.qml; files.sh copies a notification's
# pictures with it, and the clipboard's capture.sh checks an image with
# picture_type). The program names the picture: an MPRIS player's cover, a
# tray icon's, a notification's, a file copied. Qt would load it as it is,
# and it may be
#
#   - a pipe or a device, which Qt, opening it, waits on for good: the
#     shell's picture loading, or its whole main thread (a tray icon);
#   - a file another program holds a lease on, which an open waits on;
#   - an SVG that names another file (<image xlink:href="/a/pipe">), which
#     Qt's SVG reader opens, whatever the copy is called.
#
# So the shell loads a copy made here, and only of a picture that names no
# other file:
#
#   - the file is looked at without opening it (O_PATH), a regular file
#     alone, then opened by that look without waiting (O_NONBLOCK: a lease
#     refuses it at once) and checked again as opened; 5 MiB at most, all
#     within 1 s (a mount that hangs);
#   - kept as it is when its first bytes are a PNG's, a JPEG's, a GIF's, a
#     WebP's, a BMP's, a TIFF's or an XPM's (picture_type), which name no
#     file (Qt would take any other as what it says it is); anything else
#     is drawn as a PNG by librsvg, from its standard input, where it has no
#     file of its own to find another by and loads none, 512 px at most a
#     side, within 1 s, in Nova's sandbox (below), as an SVG may be any
#     file whose first bytes are no picture's; what does not draw gets no
#     copy;
#   - read and drawn with memory capped (prlimit --as): a picture that
#     says it is huge, or an SVG whose pattern is, is refused rather than
#     take gigabytes;
#   - written in a folder of the job's own (mktemp), where no file or link
#     anyone left is followed, and moved into place whole; the user's alone
#     to read (umask 077), as the file named may be any the user can read (a
#     key, through a link).
#
# A player's cover may be at an https address (fetch): Qt would fetch it
# from wherever it is sent, this computer's own services too, so it is
# fetched here, and only from an address on the internet, 1 MiB at most,
# and not on a metered connection.
#
# A thumbnail (thumb) is of a file in a folder the user looks through, in
# the file picker, the image picker or Quick Look: a download, a photo. It
# is read the same way, 64 MiB at most within 3 s, and its size read from
# its header, nothing of it decoded: one that says it is past 16384 by
# 16384 pixels is refused at once, and one a decoder would read as another
# size (a GIF's frame past its screen, a JPEG marker libjpeg reads
# otherwise) is of a size unknown. A picture kept as it is stays so when
# its header says it is twice the room a side at most (4 times <px>
# squared pixels), as Qt decodes that at the room's size sooner than
# anything would draw it smaller. Any other is drawn as a PNG of <px> a
# side at most within 3 s, else it gets no copy: a picture (a PNG, a JPEG,
# a GIF, a WebP, a TIFF, an AVIF, a HEIC) by vipsthumbnail, an SVG by
# librsvg from its standard input, each in Nova's sandbox, nova-sandboxed
# (the file and a folder to write in, nothing else of the user's, no
# network). What a decoder draws is taken only as a PNG whose header says
# it is the size asked for at most. vips reads no BMP of its own
# (ImageMagick's reader, which Nova does not install), so a BMP past the
# room gets none.
#
# A `file`, `icon` or `web` job's picture may be for a room the shell shows
# it in, <px> a side (a `room` job before it): then it is kept as a
# thumbnail is, as it is when its header says it is twice the room a side
# at most, else drawn no larger than the room by vips in the sandbox, and
# refused when it says it is past 16384 by 16384; an SVG is drawn at the
# room's size.
#
# Each `file`, `thumb`, `icon` and `web` job says "ok" or "no" on a line of
# its own, in order.
#
#   file <from> <to>             the picture file <from>
#   thumb <px> <from> <to>       a thumbnail of the file <from> for <px> a side
#   web <url> <to>               the picture at the https address <url>
#   icon <dirs> <name> <to>      the icon <name> an app keeps outside an icon
#                                theme (a tray icon's IconThemePath, folders
#                                with : between), as Quickshell looks for it:
#                                <dir>/<name>, else with a picture's ending
#   room <px>                    the next job's picture is for a room <px> a
#                                side, 1 to 4096 (says nothing)
#   clear <dir>                  <dir> made, the user's alone, and emptied (a
#                                shell's first run)
#   drop <file>                  a copy no longer kept
#
# Sourced (files.sh, capture.sh), it gives copy <from> <to> [<px>] and
# picture_type <file> alone.

# No errexit: a job that fails says "no", and the jobs after it run.
set -uo pipefail

PICTURE_LIMIT=5242880
WEB_LIMIT=1048576
THUMB_LIMIT=67108864
# A thumbnail's picture says it is this many pixels at most (16384 by
# 16384): one that says more is refused by its header, before anything
# decodes it.
THUMB_PIXELS=268435456
# The address space python may take (it reads a MiB at a time), and
# librsvg's and vips's (an SVG whose pattern makes it 3 GB is refused;
# vips, two threads of it, streams a picture through in far less, but its
# libraries alone take half of this).
PYTHON_MEMORY=268435456
DRAW_MEMORY=1073741824
# Nova's sandbox for a decoder (src/cli/bin/nova-sandboxed): the one file,
# read-only, a folder to write in, and nothing else of the user's, nor the
# network. NOVA_SANDBOXED names another, as for Quick Look's bin/thumb: a
# test's.
SANDBOXED=${NOVA_SANDBOXED:-/usr/lib/nova/bin/nova-sandboxed}

# <memory> <seconds> <command...>: the command within <seconds>, killed a
# second after if it does not end when told (a decoder that ignores
# SIGTERM), its address space <memory> at most, and no core dump.
held() {
  local memory=$1 seconds=$2
  shift 2
  timeout -k 1 "$seconds" prlimit --as="$memory" --core=0 -- "$@"
}

# python3 -I -c "$PICTURE_OPEN" <to> <limit> <from>...: the first <from>
# that is a regular file of <limit> bytes at most, read to <to>, made new
# (O_EXCL, O_NOFOLLOW), a MiB at a time; 1 for none. Each is looked at
# through O_PATH, which opens nothing (a device's open can do things), then
# opened by that look with O_NONBLOCK (a lease refuses the open at once)
# and O_NOCTTY, and checked again as opened; one that grows past <limit> as
# it is read gets no copy.
PICTURE_OPEN='
import os, stat, sys
to, limit = sys.argv[1], int(sys.argv[2])
for name in sys.argv[3:]:
    try:
        look = os.open(name, os.O_PATH | os.O_CLOEXEC)
    except OSError:
        continue
    try:
        seen = os.fstat(look)
        if not stat.S_ISREG(seen.st_mode) or seen.st_size > limit:
            continue
        opened = os.open("/proc/self/fd/%d" % look, os.O_RDONLY | os.O_NONBLOCK | os.O_NOCTTY | os.O_CLOEXEC)
    except OSError:
        continue
    finally:
        os.close(look)
    total = 0
    try:
        with os.fdopen(opened, "rb") as source:
            now = os.fstat(source.fileno())
            if not stat.S_ISREG(now.st_mode) or (now.st_dev, now.st_ino) != (seen.st_dev, seen.st_ino):
                continue
            with os.fdopen(os.open(to, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW | os.O_CLOEXEC, 0o600), "wb") as copy:
                while total <= limit:
                    chunk = source.read(1 << 20)
                    if not chunk:
                        break
                    total += len(chunk)
                    copy.write(chunk)
    except OSError:
        total = limit + 1
    if total > limit:
        try:
            os.unlink(to)
        except OSError:
            pass
        continue
    sys.exit(0)
sys.exit(1)
'

# python3 -I -c "$PICTURE_SIZE" <file>: a PNG's, a JPEG's, a GIF's, a
# WebP's, a BMP's or an XPM's width and height, by its header alone, nothing
# of it decoded, on a line (each 2^31 at most); 1 for none, and for one a
# decoder would read as another size (a GIF's frame past its screen).
PICTURE_SIZE='
import re, struct, sys
def say(w, h):
    if w > 0 and h > 0:
        print(min(w, 1 << 31), min(h, 1 << 31))
        sys.exit(0)
    sys.exit(1)
with open(sys.argv[1], "rb") as f:
    head = f.read(32)
    if head[:8] == b"\x89PNG\r\n\x1a\n" and head[12:16] == b"IHDR":
        say(*struct.unpack(">II", head[16:24]))
    if head[:6] in (b"GIF87a", b"GIF89a"):
        # Its logical screen, when every frame is inside it: Qt decodes a
        # frame whole, past the screen too, and shows the screen.
        w, h = struct.unpack("<HH", head[6:10])
        data = head + f.read()
        at = 13 + (3 << ((data[10] & 7) + 1) if data[10] & 0x80 else 0)
        while at < len(data) and data[at] != 0x3B:
            if data[at] == 0x21:
                at += 2
            elif data[at] == 0x2C and at + 10 <= len(data):
                x, y, fw, fh, flags = struct.unpack("<HHHHB", data[at + 1:at + 10])
                if x + fw > w or y + fh > h:
                    sys.exit(1)
                at += 11 + (3 << ((flags & 7) + 1) if flags & 0x80 else 0)
            else:
                sys.exit(1)
            while at < len(data) and data[at]:
                at += data[at] + 1
            at += 1
        say(w, h)
    if head[:4] == b"RIFF" and head[8:12] == b"WEBP" and len(head) >= 30:
        if head[12:16] == b"VP8X":
            say(1 + int.from_bytes(head[24:27], "little"), 1 + int.from_bytes(head[27:30], "little"))
        if head[12:16] == b"VP8L" and head[20] == 0x2F:
            bits = int.from_bytes(head[21:25], "little")
            say((bits & 0x3FFF) + 1, ((bits >> 14) & 0x3FFF) + 1)
        if head[12:16] == b"VP8 ":
            w, h = struct.unpack("<HH", head[26:30])
            say(w & 0x3FFF, h & 0x3FFF)
    if head[:2] == b"BM" and len(head) >= 26:
        if struct.unpack("<I", head[14:18])[0] == 12:
            say(*struct.unpack("<HH", head[18:22]))
        w, h = struct.unpack("<ii", head[18:26])
        say(abs(w), abs(h))
    if head.startswith(b"/* XPM */"):
        # Qt reads the size from the first quoted string in the file,
        # wherever it is (a comment, a string before the array): one that
        # does not start with two numbers here is of a size unknown.
        found = re.match(rb"[^\"]*\"\s*(\d{1,10})\s+(\d{1,10})(?!\d)", head + f.read(65536))
        if found:
            say(int(found.group(1)), int(found.group(2)))
    if head[:3] == b"\xff\xd8\xff":
        f.seek(2)
        while True:
            byte = f.read(1)
            if byte != b"\xff":
                break
            while byte == b"\xff":
                byte = f.read(1)
            if not byte:
                break
            marker = byte[0]
            if marker == 0x01 or 0xD0 <= marker <= 0xD7:
                continue
            # A marker libjpeg reads otherwise ends the walk, the size
            # unknown: FF 00 is to it no marker but a byte it skips, and a
            # segment read here would hide the frame it then decodes.
            if not (0xC0 <= marker <= 0xCF and marker != 0xC8 or 0xDB <= marker <= 0xDD or 0xE0 <= marker <= 0xEF or marker == 0xFE):
                break
            size = f.read(2)
            if len(size) < 2:
                break
            length = struct.unpack(">H", size)[0]
            if 0xC0 <= marker <= 0xCF and marker not in (0xC4, 0xC8, 0xCC):
                frame = f.read(5)
                if len(frame) == 5:
                    h, w = struct.unpack(">HH", frame[1:5])
                    say(w, h)
                break
            if length < 2:
                break
            f.seek(length - 2, 1)
sys.exit(1)
'

# python3 -I -c "$PICTURE_PUBLIC" <host> <port> [<test>]: the first of
# <host>'s addresses that is on the internet, on a line; 1 for none. Not
# this computer's, a private network's, a link-local, a shared (CGNAT) or a
# unique-local one (ipaddress's is_global), a multicast or an IPv6
# site-local one (fec0::/10), an IPv4-compatible or IPv4-translated IPv6
# one (::a.b.c.d, ::ffff:0:a.b.c.d, which ipaddress takes for global), nor
# one of those inside an IPv6 one (IPv4-mapped, NAT64). <test> is the
# address a test's own server is at, taken though it is none of those.
PICTURE_PUBLIC='
import ipaddress, socket, sys
host, port = sys.argv[1], int(sys.argv[2])
test = sys.argv[3] if len(sys.argv) > 3 else ""
def public(ip):
    if ip.is_multicast:
        return False
    if ip.version == 6:
        if ip.is_site_local or ip in ipaddress.ip_network("::/96") or ip in ipaddress.ip_network("::ffff:0:0:0/96"):
            return False
        inner = ip.ipv4_mapped
        if inner is None and ip in ipaddress.ip_network("64:ff9b::/96"):
            inner = ipaddress.ip_address(int(ip) & 0xFFFFFFFF)
        if inner is not None:
            return public(inner)
    return ip.is_global
try:
    found = socket.getaddrinfo(host, port, type=socket.SOCK_STREAM)
except OSError:
    sys.exit(1)
for info in found:
    address = info[4][0]
    if address == test or public(ipaddress.ip_address(address)):
        print(address)
        sys.exit(0)
sys.exit(1)
'

# The kind of picture the file <1> is by its first bytes, on a line: png,
# jpeg, gif, webp, bmp, tiff or xpm, pictures that name no other file; 1 for
# any other.
picture_type() {
  local start
  start=$(head -c 12 -- "$1" 2>/dev/null | od -An -tx1 | tr -d ' \n')
  case $start in
    89504e470d0a1a0a*) echo png ;;
    ffd8ff*) echo jpeg ;;
    474946383[79]61*) echo gif ;;
    52494646????????57454250) echo webp ;;
    424d*) echo bmp ;;
    49492a00* | 4d4d002a*) echo tiff ;;
    2f2a2058504d202a2f*) echo xpm ;;
    *) return 1 ;;
  esac
}

# Whether the PNG <1> a decoder drew may be loaded: a regular file, not a
# link, whose first bytes are a PNG's, and whose header says it is <2> px
# a side at most. A decoder a crafted file took over could leave any
# picture there, one of a billion pixels too.
fits() {
  local size width height
  [[ ! -L $1 && -f $1 && $(picture_type "$1") == png ]] || return 1
  size=$(held "$PYTHON_MEMORY" 1 python3 -I -c "$PICTURE_SIZE" "$1" 2>/dev/null) || return 1
  read -r width height <<<"$size"
  ((width <= $2 && height <= $2))
}

# The SVG <1>, in the job's own folder, drawn by librsvg from its standard
# input, where it has no file of its own to find another by and loads none,
# as the PNG <2>, <3> px a side at most, within <4> s: in Nova's sandbox
# (SANDBOXED), which sees <1>, read-only, and an empty folder beside it,
# and nothing else of the user's, nor the network, as what is taken for an
# SVG is any file whose first bytes are no picture's (a picker's download);
# its memory capped, what it writes 64 MiB at most.
draw() {
  local out=${1%/*}/drawn
  mkdir -- "$out" || return 1
  { timeout -k 1 "$4" prlimit --as="$DRAW_MEMORY" --fsize="$THUMB_LIMIT" --core=0 -- \
    "$SANDBOXED" "$1" "$out" rsvg-convert --width "$3" --height "$3" --keep-aspect-ratio --format png <"$1" >"$2"; } 2>/dev/null \
    && fits "$2" "$3"
}

# The file read to <1>, in the job's own folder, put at <2> as a picture the
# shell may load, for a room <3> px a side when one is given: one
# picture_type knows as it is, or with a room as pixels says; anything else
# drawn as a PNG (an SVG), the room's size at most, 512 px without one.
place() {
  local read=$1 to=$2 px=${3:-} kept=$1
  if ! picture_type "$read" >/dev/null; then
    draw "$read" "$read.png" "${px:-512}" 1 || return 1
    kept=$read.png
  elif [[ -n $px ]]; then
    kept=$(pixels "$read" "$px") || return 1
  fi
  mv -f -- "$kept" "$to"
}

# Whether <1> is a room the shell may ask a picture for: none, or 1 to 4096
# px a side.
room_size() { [[ -z $1 ]] || { [[ $1 =~ ^[1-9][0-9]{0,3}$ ]] && (($1 <= 4096)); }; }

# What a thumbnail may be drawn from, by its first bytes: what
# picture_type says, or heif, an AVIF or a HEIC (an ISO file whose "ftyp"
# box says one of their brands), which vips reads with libheif; 1 for
# anything else.
thumb_type() {
  local start
  picture_type "$1" && return
  start=$(head -c 12 -- "$1" 2>/dev/null | od -An -tx1 | tr -d ' \n')
  case $start in
    # avif, avis, heic, heix, mif1.
    ????????6674797061766966 | ????????6674797061766973 | ????????6674797068656963 | ????????6674797068656978 | \
      ????????667479706d696631) echo heif ;;
    *) return 1 ;;
  esac
}

# The picture <1>, in the job's own folder, drawn as the PNG <1>.png, <2> px
# a side at most, by vipsthumbnail, turned as a camera says (an EXIF
# orientation), a GIF's or a WebP's first frame: in Nova's sandbox
# (SANDBOXED), which sees <1>, read-only, and a folder of its own beside
# it to write in, and nothing else of the user's, nor the network; its
# memory capped, its files 64 MiB at most, within 3 s, and nothing of it
# left running after (the sandbox's processes end with it). What it leaves
# is taken only as fits says. A picture vips has no reader for (a BMP:
# its own goes through ImageMagick, which Nova does not install) is drawn
# as none.
shrink() {
  local read=$1 px=$2 out=${1%/*}/drawn
  mkdir -- "$out" || return 1
  # In braces, so that bash's own word of a decoder killed ("Killed") goes
  # with the decoder's.
  { timeout -k 1 3 prlimit --as="$DRAW_MEMORY" --fsize="$THUMB_LIMIT" --core=0 -- \
    "$SANDBOXED" "$read" "$out" vipsthumbnail "$read" --vips-concurrency=2 --size "${px}x${px}>" -o "$out/thumb.png"; } \
    >/dev/null 2>&1 || return 1
  fits "$out/thumb.png" "$px" && mv -f -- "$out/thumb.png" "$read.png"
}

# The picture <1>, in the job's own folder, as it may be shown in a room <2>
# px a side, its file on a line: <1> itself when its header says it is 4
# times <2> squared pixels at most (twice the room a side), as Qt decodes
# it at the room's size sooner than anything would draw it smaller; else
# <1>.png, drawn by vips (shrink): one past that, one whose size the header
# does not say (a TIFF), an AVIF or a HEIC. A picture whose header says it
# is more than THUMB_PIXELS is refused at once.
pixels() {
  local read=$1 px=$2 size width height
  if size=$(held "$PYTHON_MEMORY" 1 python3 -I -c "$PICTURE_SIZE" "$read" 2>/dev/null); then
    read -r width height <<<"$size"
    ((width * height <= THUMB_PIXELS)) || return 1
    if ((width * height <= 4 * px * px)); then
      printf '%s\n' "$read"
      return
    fi
  fi
  shrink "$read" "$px" || return 1
  printf '%s\n' "$read.png"
}

# The file read to <1>, in the job's own folder, put at <3> as a thumbnail
# for <2> px a side: a picture thumb_type knows as pixels says, anything
# else drawn as an SVG is, by librsvg (draw).
place_thumb() {
  local read=$1 px=$2 to=$3 kept
  if thumb_type "$read" >/dev/null; then
    kept=$(pixels "$read" "$px") || return 1
  else
    draw "$read" "$read.png" "$px" 3 || return 1
    kept=$read.png
  fi
  mv -f -- "$kept" "$to"
}

# A folder of the job's own beside <1>, on a line, for what it reads before
# it is a copy; done <folder> empties and removes it.
workplace() { mktemp -d -- "${1%/*}/.copy.XXXXXX"; }
done_with() { rm -f -- "$1/read" "$1/read.png"; rm -rf -- "$1/drawn"; rmdir -- "$1" 2>/dev/null; }

# The first of <from>... that is a regular file, copied to <to> as a picture
# the shell may load, for a room <px> a side when <px> is not ""; 1 when
# none is, it is bigger than the limit, did not come within 1 s, or is no
# picture.
copy_first() { # px to from...
  local px=$1 to=$2 work status=1
  shift 2
  room_size "$px" || return 1
  work=$(workplace "$to") || return 1
  if held "$PYTHON_MEMORY" 1 python3 -I -c "$PICTURE_OPEN" "$work/read" "$PICTURE_LIMIT" "$@" 2>/dev/null \
    && place "$work/read" "$to" "$px"; then
    status=0
  fi
  done_with "$work"
  return "$status"
}

# <from> copied to <to>, for a room <px> a side if given (copy_first).
copy() { copy_first "${3:-}" "$2" "$1"; }

# A thumbnail of <from> for <px> a side, at <to>: read as copy_first
# reads it, THUMB_LIMIT at most within 3 s, and put in place by place_thumb.
thumbnail() { # px from to
  local px=$1 from=$2 to=$3 work status=1
  [[ $px =~ ^[1-9][0-9]{0,3}$ ]] && ((px <= 4096)) || return 1
  work=$(workplace "$to") || return 1
  if held "$PYTHON_MEMORY" 3 python3 -I -c "$PICTURE_OPEN" "$work/read" "$THUMB_LIMIT" "$from" 2>/dev/null \
    && place_thumb "$work/read" "$px" "$to"; then
    status=0
  fi
  done_with "$work"
  return "$status"
}

# The icon <name> an app keeps in <dirs>, copied to <to>, for a room <px> a
# side if given: the first of its files there that is one.
icon() {
  local list=$1 name=$2 to=$3 px=${4:-} dir
  local -a dirs files=()
  [[ $name =~ ^[A-Za-z0-9_][A-Za-z0-9_.+-]{0,254}$ ]] || return 1
  IFS=: read -ra dirs <<<"$list"
  for dir in "${dirs[@]}"; do
    [[ $dir == /* ]] && files+=("$dir/$name" "$dir/$name".{png,svg,xpm})
  done
  ((${#files[@]} > 0)) && copy_first "$px" "$to" "${files[@]}"
}

# NetworkManager's Metered: 1 is yes, 3 a guess of yes (a phone's hotspot);
# no answer (no NetworkManager, a bus that is not there) is yes too, as the
# cover can wait.
metered() {
  local value
  value=$(timeout -k 1 1 busctl --system get-property org.freedesktop.NetworkManager /org/freedesktop/NetworkManager \
    org.freedesktop.NetworkManager Metered 2>/dev/null) || return 0
  [[ $value == "u 1" || $value == "u 3" ]]
}

# The address a test's own server is at (NOVA_PICTURE_TEST_ADDRESS), for
# PICTURE_PUBLIC: taken only by this script in its source tree, beside the
# tests (tests/unit/shell), so that an installed shell never fetches from
# this computer or a private network, whatever its environment says.
test_address() {
  [[ -d ${BASH_SOURCE[0]%/*}/../../../tests/unit/shell ]] && printf '%s' "${NOVA_PICTURE_TEST_ADDRESS:-}"
}

# The picture at <url> fetched to <to>, for a room <px> a side if given; 1
# when the connection is metered (or NetworkManager says nothing), the host
# has no address on the internet, the answer is not a 200 within 3 s (no
# redirect is followed), is over 1 MiB or is no picture. The host's address
# is looked up first and the fetch held to it (--resolve), so that it cannot
# be another by the time curl asks. curl reads nothing of the user's: no
# curlrc (-q, first), so no cookies and no .netrc, and no proxy (--noproxy
# '*'), which would be sent the host's name to connect to as it pleases,
# past --resolve; one address, never a pattern of curl's (--globoff); https
# alone, all within 4 s whatever curl does.
fetch() {
  local url=$1 to=$2 px=${3:-} host port address work code status=1
  room_size "$px" || return 1
  [[ $url =~ ^https://([A-Za-z0-9.-]+|\[[0-9A-Fa-f:.]+\])(:([0-9]{1,5}))?([/?#][^[:space:]]*)?$ ]] || return 1
  host=${BASH_REMATCH[1]#[} port=${BASH_REMATCH[3]:-443}
  host=${host%]}
  metered && return 1
  address=$(held "$PYTHON_MEMORY" 2 python3 -I -c "$PICTURE_PUBLIC" "$host" "$port" "$(test_address)" 2>/dev/null) || return 1
  [[ $address == *:* ]] && address="[$address]"
  work=$(workplace "$to") || return 1
  if code=$(timeout -k 1 4 curl -q --silent --globoff --proto =https --proto-redir =https --max-redirs 0 \
    --noproxy '*' --resolve "$host:$port:$address" --max-filesize "$WEB_LIMIT" --max-time 3 \
    --output "$work/read" --write-out '%{http_code}' --url "$url" 2>/dev/null) \
    && [[ $code == 200 ]] && (($(stat -c%s -- "$work/read" 2>/dev/null || echo "$WEB_LIMIT"1) <= WEB_LIMIT)) \
    && place "$work/read" "$to" "$px"; then
    status=0
  fi
  done_with "$work"
  return "$status"
}

[[ ${BASH_SOURCE[0]} == "$0" ]] || return 0

umask 077

say() { if "$@"; then echo ok; else echo no; fi; }

# The room the next job's picture is for (room), "" for none.
room=''
while (($# > 0)); do
  case $1 in
    room)
      (($# >= 2)) || exit 2
      # A room that is none (0, 5000, a word) is kept as given: the job
      # it is for says no.
      room=${2:-x}
      shift 2
      continue
      ;;
    file)
      (($# >= 3)) || exit 2
      say copy "$2" "$3" "$room"
      shift 3
      ;;
    thumb)
      (($# >= 4)) || exit 2
      say thumbnail "$2" "$3" "$4"
      shift 4
      ;;
    web)
      (($# >= 3)) || exit 2
      say fetch "$2" "$3" "$room"
      shift 3
      ;;
    icon)
      (($# >= 4)) || exit 2
      say icon "$2" "$3" "$4" "$room"
      shift 4
      ;;
    clear)
      (($# >= 2)) || exit 2
      mkdir -p -- "$2" && chmod 700 -- "$2" && find "$2" -mindepth 1 -delete
      shift 2
      ;;
    drop)
      (($# >= 2)) || exit 2
      rm -f -- "$2"
      shift 2
      ;;
    *)
      echo "picture-copy.sh: no job named $1" >&2
      exit 2
      ;;
  esac
  room=''
done
