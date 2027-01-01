#!/bin/bash
# picture-copy.sh <job>...: pictures another program names, copied where the
# shell may load them (Commons/Pictures.qml). The file may be a pipe, a device
# or one another program holds a lease on, which Qt would wait on for good; an
# SVG that names such a file; or a picture that takes gigabytes to read. So:
#
#   - it is looked at without opening it, opened without waiting, and read
#     within a second, 5 MiB at most (a thumbnail's 64 MiB within 3 s);
#   - a PNG, JPEG, GIF, WebP, BMP, TIFF or XPM, which name no file, is kept as
#     it is; anything else is drawn as a PNG by librsvg from its standard
#     input, where it finds no other file;
#   - with a room, one that says it is more than twice the room a side is drawn
#     smaller by vips, and one past 16384x16384 is refused unread;
#   - librsvg and vips run in Nova's sandbox with their memory capped, and what
#     they leave is taken only as a PNG of the size asked for;
#   - an address is fetched only from the internet, not from this computer or
#     its network, 1 MiB at most, and not on a metered connection.
#
# The jobs, which each say "ok" or "no" on a line of their own:
#
#   file <from> <to>          the picture file <from>
#   thumb <px> <from> <to>    a thumbnail of it, <px> a side
#   web <url> <to>            the picture at an https address
#   icon <dirs> <name> <to>   an app's own icon: <dir>/<name>, else with a
#                             picture's ending (<dirs> with : between)
#
# and those that say nothing:
#
#   room <px>                 the next job's picture is for <px> a side, 1 to
#                             4096
#   clear <dir>               <dir> made, the user's alone, and emptied
#   drop <file>               a copy no longer kept
#
# Sourced, it gives copy <from> <to> [<px>] and picture_type <file>.

# No errexit: a job that fails says "no", and the jobs after it run.
set -uo pipefail

PICTURE_LIMIT=5242880
WEB_LIMIT=1048576
THUMB_LIMIT=67108864
THUMB_PIXELS=268435456
# An SVG whose pattern makes it 3 GB is refused; vips streams a picture through.
PYTHON_MEMORY=268435456
DRAW_MEMORY=1073741824
# Sees the one file, a folder to write in, and nothing else of the user's, nor
# the network.
SANDBOXED=${NOVA_SANDBOXED:-/usr/lib/nova/bin/nova-sandboxed}

# <memory> <seconds> <command...>
held() {
  local memory=$1 seconds=$2
  shift 2
  timeout -k 1 "$seconds" prlimit --as="$memory" --core=0 -- "$@"
}

# python3 -I -c "$PICTURE_OPEN" <to> <limit> <from>...: the first <from> that is
# a file of <limit> bytes at most, read to <to>, made new. O_PATH opens nothing;
# O_NONBLOCK does not wait for a lease.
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

# python3 -I -c "$PICTURE_SIZE" <file>: its width and height by its header alone;
# 1 for none, and for one a decoder could read as another size.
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
        # Its screen, when every frame is in it: Qt decodes a frame whole.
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
        # Qt reads the size from the first quoted string, wherever it is.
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
            # One libjpeg reads otherwise could hide the frame it decodes.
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

# python3 -I -c "$PICTURE_PUBLIC" <host> <port> [<test>]: the first of <host>'s
# addresses that is on the internet, an IPv4 one inside an IPv6 one counted as
# itself; 1 for none. <test> is a test's own server's.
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

# The kind of picture <1> is by its first bytes; 1 for one that may name a file.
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

# Whether what a decoder left at <1> is a PNG of <2> px a side at most: a file
# made to take the decoder over could have it leave anything.
fits() {
  local size width height
  [[ ! -L $1 && -f $1 && $(picture_type "$1") == png ]] || return 1
  size=$(held "$PYTHON_MEMORY" 1 python3 -I -c "$PICTURE_SIZE" "$1" 2>/dev/null) || return 1
  read -r width height <<<"$size"
  ((width <= $2 && height <= $2))
}

# The SVG <1> as the PNG <2>, <3> px a side at most, within <4> s.
draw() {
  local out=${1%/*}/drawn
  mkdir -- "$out" || return 1
  { timeout -k 1 "$4" prlimit --as="$DRAW_MEMORY" --fsize="$THUMB_LIMIT" --core=0 -- \
    "$SANDBOXED" "$1" "$out" rsvg-convert --width "$3" --height "$3" --keep-aspect-ratio --format png <"$1" >"$2"; } 2>/dev/null \
    && fits "$2" "$3"
}

# The file read to <1> put at <2>, for a room <3> px a side when one is given.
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

room_size() { [[ -z $1 ]] || { [[ $1 =~ ^[1-9][0-9]{0,3}$ ]] && (($1 <= 4096)); }; }

# picture_type, and heif for an AVIF or a HEIC, which vips reads.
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

# The picture <1> drawn as the PNG <1>.png, <2> px a side at most, turned as the
# camera says. vips has no reader for a BMP.
shrink() {
  local read=$1 px=$2 out=${1%/*}/drawn
  mkdir -- "$out" || return 1
  # In braces, for bash's own word of a decoder killed.
  { timeout -k 1 3 prlimit --as="$DRAW_MEMORY" --fsize="$THUMB_LIMIT" --core=0 -- \
    "$SANDBOXED" "$read" "$out" vipsthumbnail "$read" --vips-concurrency=2 --size "${px}x${px}>" -o "$out/thumb.png"; } \
    >/dev/null 2>&1 || return 1
  fits "$out/thumb.png" "$px" && mv -f -- "$out/thumb.png" "$read.png"
}

# The picture <1> for a room <2> px a side, its file on a line: itself up to
# twice the room a side, as Qt decodes that sooner than it could be drawn
# smaller; else <1>.png.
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

# The file read to <1> put at <3> as a thumbnail, <2> px a side.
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

# A folder of the job's own beside <1>, where no link anyone left is followed.
workplace() { mktemp -d -- "${1%/*}/.copy.XXXXXX"; }
done_with() { rm -f -- "$1/read" "$1/read.png"; rm -rf -- "$1/drawn"; rmdir -- "$1" 2>/dev/null; }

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

copy() { copy_first "${3:-}" "$2" "$1"; }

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

# Yes, or a guessed yes; no answer is yes too, as a cover can wait.
metered() {
  local value
  value=$(timeout -k 1 1 busctl --system get-property org.freedesktop.NetworkManager /org/freedesktop/NetworkManager \
    org.freedesktop.NetworkManager Metered 2>/dev/null) || return 0
  [[ $value == "u 1" || $value == "u 3" ]]
}

# The address of a test's own server: taken only in the source tree.
test_address() {
  [[ -d ${BASH_SOURCE[0]%/*}/../../../tests/unit/shell ]] && printf '%s' "${NOVA_PICTURE_TEST_ADDRESS:-}"
}

# The host's address is looked up first and the fetch held to it, so that it
# cannot be another by the time curl asks. curl reads nothing of the user's (-q)
# and goes through no proxy, which could connect where it pleases.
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

room=''
while (($# > 0)); do
  case $1 in
    room)
      (($# >= 2)) || exit 2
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
