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
#     side, within 1 s; what does not draw gets no copy;
#   - written in a folder of the job's own (mktemp), where no file or link
#     anyone left is followed, and moved into place whole; the user's alone
#     to read (umask 077), as the file named may be any the user can read (a
#     key, through a link).
#
# A player's cover may be at an https address (fetch): Qt would fetch it
# from wherever it is sent, this computer's own services too, so it is
# fetched here, and only from an address on the internet, 1 MiB at most,
# and not on a metered connection. Each `file`, `icon` and `web` job says
# "ok" or "no" on a line of its own, in order.
#
#   file <from> <to>             the picture file <from>
#   web <url> <to>               the picture at the https address <url>
#   icon <dirs> <name> <to>      the icon <name> an app keeps outside an icon
#                                theme (a tray icon's IconThemePath, folders
#                                with : between), as Quickshell looks for it:
#                                <dir>/<name>, else with a picture's ending
#   clear <dir>                  <dir> made, the user's alone, and emptied (a
#                                shell's first run)
#   drop <file>                  a copy no longer kept
#
# Sourced (files.sh, capture.sh), it gives copy <from> <to> and picture_type
# <file> alone.

# No errexit: a job that fails says "no", and the jobs after it run.
set -uo pipefail

PICTURE_LIMIT=5242880
WEB_LIMIT=1048576

# python3 -I -c "$PICTURE_OPEN" <to> <limit> <from>...: the first <from>
# that is a regular file of <limit> bytes at most, read to <to>, made new
# (O_EXCL, O_NOFOLLOW); 1 for none. Each is looked at through O_PATH, which
# opens nothing (a device's open can do things), then opened by that look
# with O_NONBLOCK (a lease refuses the open at once) and O_NOCTTY, and
# checked again as opened.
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
    with os.fdopen(opened, "rb") as source:
        now = os.fstat(source.fileno())
        if not stat.S_ISREG(now.st_mode) or (now.st_dev, now.st_ino) != (seen.st_dev, seen.st_ino):
            continue
        data = source.read(limit + 1)
    if len(data) > limit:
        continue
    with os.fdopen(os.open(to, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW | os.O_CLOEXEC, 0o600), "wb") as copy:
        copy.write(data)
    sys.exit(0)
sys.exit(1)
'

# python3 -I -c "$PICTURE_PUBLIC" <host> <port> [<test>]: the first of
# <host>'s addresses that is on the internet, on a line; 1 for none. Not
# this computer's, a private network's, a link-local, a shared (CGNAT) or a
# unique-local one (ipaddress's is_global), nor one of those inside an IPv6
# one (IPv4-mapped, NAT64). <test> is the address a test's own server is
# at, taken though it is none of those.
PICTURE_PUBLIC='
import ipaddress, socket, sys
host, port = sys.argv[1], int(sys.argv[2])
test = sys.argv[3] if len(sys.argv) > 3 else ""
def public(ip):
    if ip.version == 6:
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

# The file read to <1>, in the job's own folder, put at <2> as a picture the
# shell may load: as it is when picture_type knows it, else drawn as a PNG
# (an SVG), from the standard input.
place() {
  local read=$1 to=$2
  if ! picture_type "$read" >/dev/null; then
    if ! timeout 1 rsvg-convert --width 512 --height 512 --keep-aspect-ratio --format png <"$read" >"$read.png" 2>/dev/null \
      || [[ $(picture_type "$read.png") != png ]]; then
      return 1
    fi
    read=$read.png
  fi
  mv -f -- "$read" "$to"
}

# A folder of the job's own beside <1>, on a line, for what it reads before
# it is a copy; done <folder> empties and removes it.
workplace() { mktemp -d -- "${1%/*}/.copy.XXXXXX"; }
done_with() { rm -f -- "$1/read" "$1/read.png"; rmdir -- "$1" 2>/dev/null; }

# The first of <from>... that is a regular file, copied to <to> as a picture
# the shell may load; 1 when none is, it is bigger than the limit, did not
# come within 1 s, or is no picture.
copy_first() { # to from...
  local to=$1 work status=1
  shift
  work=$(workplace "$to") || return 1
  if timeout 1 python3 -I -c "$PICTURE_OPEN" "$work/read" "$PICTURE_LIMIT" "$@" 2>/dev/null \
    && place "$work/read" "$to"; then
    status=0
  fi
  done_with "$work"
  return "$status"
}

# <from> copied to <to> (copy_first).
copy() { copy_first "$2" "$1"; }

# The icon <name> an app keeps in <dirs>, copied to <to>: the first of its
# files there that is one.
icon() {
  local list=$1 name=$2 to=$3 dir
  local -a dirs files=()
  [[ $name =~ ^[A-Za-z0-9_][A-Za-z0-9_.+-]{0,254}$ ]] || return 1
  IFS=: read -ra dirs <<<"$list"
  for dir in "${dirs[@]}"; do
    [[ $dir == /* ]] && files+=("$dir/$name" "$dir/$name".{png,svg,xpm})
  done
  ((${#files[@]} > 0)) && copy_first "$to" "${files[@]}"
}

# NetworkManager's Metered: 1 is yes, 3 a guess of yes (a phone's hotspot).
metered() {
  local value
  value=$(timeout 1 busctl --system get-property org.freedesktop.NetworkManager /org/freedesktop/NetworkManager \
    org.freedesktop.NetworkManager Metered 2>/dev/null) || return 1
  [[ $value == "u 1" || $value == "u 3" ]]
}

# The picture at <url> fetched to <to>; 1 when the connection is metered,
# the host has no address on the internet, the answer is not a 200 within
# 3 s (no redirect is followed), is over 1 MiB or is no picture. The host's
# address is looked up first and the fetch held to it (--resolve), so that
# it cannot be another by the time curl asks. curl reads nothing of the
# user's: no curlrc (-q, first), so no cookies and no .netrc; one address,
# never a pattern of curl's (--globoff); https alone.
fetch() {
  local url=$1 to=$2 host port address work code status=1
  [[ $url =~ ^https://([A-Za-z0-9.-]+|\[[0-9A-Fa-f:.]+\])(:([0-9]{1,5}))?([/?#][^[:space:]]*)?$ ]] || return 1
  host=${BASH_REMATCH[1]#[} port=${BASH_REMATCH[3]:-443}
  host=${host%]}
  metered && return 1
  address=$(timeout 2 python3 -I -c "$PICTURE_PUBLIC" "$host" "$port" "${NOVA_PICTURE_TEST_ADDRESS:-}" 2>/dev/null) || return 1
  [[ $address == *:* ]] && address="[$address]"
  work=$(workplace "$to") || return 1
  if code=$(curl -q --silent --globoff --proto =https --proto-redir =https --max-redirs 0 \
    --resolve "$host:$port:$address" --max-filesize "$WEB_LIMIT" --max-time 3 \
    --output "$work/read" --write-out '%{http_code}' --url "$url" 2>/dev/null) \
    && [[ $code == 200 ]] && (($(stat -c%s -- "$work/read" 2>/dev/null || echo "$WEB_LIMIT"1) <= WEB_LIMIT)) \
    && place "$work/read" "$to"; then
    status=0
  fi
  done_with "$work"
  return "$status"
}

[[ ${BASH_SOURCE[0]} == "$0" ]] || return 0

umask 077

say() { if "$@"; then echo ok; else echo no; fi; }

while (($# > 0)); do
  case $1 in
    file)
      (($# >= 3)) || exit 2
      say copy "$2" "$3"
      shift 3
      ;;
    web)
      (($# >= 3)) || exit 2
      say fetch "$2" "$3"
      shift 3
      ;;
    icon)
      (($# >= 4)) || exit 2
      say icon "$2" "$3" "$4"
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
done
