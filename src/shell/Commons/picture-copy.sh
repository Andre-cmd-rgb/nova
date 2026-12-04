#!/bin/bash
# picture-copy.sh <job>...: pictures another program names as files, copied
# where the shell may load them (Commons/Pictures.qml; files.sh copies a
# notification's pictures with it). The program names the file: an MPRIS
# player's cover, a tray icon's, a notification's picture, a file copied. It
# may be a pipe or a device, and Qt, opening one, blocks the shell's picture
# loading, or its whole main thread, for good. So the shell loads a copy
# made here: of what was opened, when that is a regular file, 5 MiB at most,
# all in 1 s (a pipe swapped in for the file after the look waits that long
# for a writer, and holds the jobs after it no longer), into a file beside
# the copy that takes its place only whole. The copies are the user's alone
# to read: the file named may be any the user can read (a key, through a
# link). A player's cover may be at an https address instead, which Qt would
# fetch from anywhere it is sent; it is fetched here, by https alone and
# within the same bounds (fetch). Each `file`, `icon` and `web` job says
# "ok" or "no" on a line of its own, in order.
#
#   file <from> <to>             the picture file <from>
#   web <url> <to>               the picture at the https address <url>
#   icon <dirs> <name> <to>      the icon <name> an app keeps outside an icon
#                                theme (a tray icon's IconThemePath, folders
#                                with : between), as Quickshell looks for it:
#                                <dir>/<name>, else with a picture's ending
#   clear <dir>                  <dir> made, and every file in it gone (a
#                                shell's first run)
#   drop <file>                  a copy no longer kept
#
# Sourced (files.sh), it gives copy <from> <to> alone.

# No errexit: a job that fails says "no", and the jobs after it run.
set -uo pipefail

PICTURE_LIMIT=5242880
# The file <1> opened, and <3> bytes of it at most written to <2>, the
# user's alone, when what was opened is a regular file.
# shellcheck disable=SC2016 # the script's own arguments
PICTURE_READ='umask 077 && exec 3<"$1" && [[ -f /dev/fd/3 ]] && head -c "$3" <&3 >"$2"'

# <from> copied to <to>; 1 when it is not a regular file, did not end within
# 1 s or is bigger than the limit. The look before the open is a quick no for
# a pipe that is there to see; what is checked is the file opened, as one
# can take another's place in between.
copy() {
  local from=$1 to=$2
  [[ -f $from ]] || return 1
  if timeout 1 bash -c "$PICTURE_READ" _ "$from" "$to.tmp" "$((PICTURE_LIMIT + 1))" 2>/dev/null \
    && (($(stat -c%s -- "$to.tmp") <= PICTURE_LIMIT)); then
    mv -f -- "$to.tmp" "$to"
  else
    rm -f -- "$to.tmp"
    return 1
  fi
}

# Whether the file <1> is a picture the shell decodes from the web, by its
# first bytes: a PNG, a JPEG, a GIF or a WebP.
picture() {
  local start
  start=$(head -c 12 -- "$1" | od -An -tx1 | tr -d ' \n')
  case $start in
    89504e470d0a1a0a* | ffd8ff* | 474946383[79]61* | 52494646????????57454250) ;;
    *) return 1 ;;
  esac
}

# The picture at <url> fetched to <to>; 1 when it is not there, is not a
# picture, is bigger than the limit or did not come within 3 s. By https
# alone, every redirect too (no http, no file://), with nothing of the
# user's: no curlrc (-q, first), so no cookies and no .netrc; one address,
# never a pattern of curl's (--globoff).
fetch() {
  local url=$1 to=$2
  [[ $url == https://* ]] || return 1
  if curl -q --silent --fail --globoff --location --max-redirs 5 --proto =https --proto-redir =https \
      --max-filesize "$PICTURE_LIMIT" --max-time 3 --output "$to.tmp" --url "$url" 2>/dev/null \
    && [[ -f $to.tmp ]] && (($(stat -c%s -- "$to.tmp") <= PICTURE_LIMIT)) && picture "$to.tmp"; then
    mv -f -- "$to.tmp" "$to"
  else
    rm -f -- "$to.tmp"
    return 1
  fi
}

# The icon <name> an app keeps in <dirs>, copied to <to>: the first of its
# files there that copies.
icon() {
  local list=$1 name=$2 to=$3 dir file
  local -a dirs
  [[ $name =~ ^[A-Za-z0-9_][A-Za-z0-9_.+-]*$ ]] || return 1
  IFS=: read -ra dirs <<<"$list"
  for dir in "${dirs[@]}"; do
    [[ $dir == /* ]] || continue
    for file in "$dir/$name" "$dir/$name".{png,svg,xpm}; do
      copy "$file" "$to" && return 0
    done
  done
  return 1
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
      mkdir -p -- "$2" && find "$2" -mindepth 1 -maxdepth 1 -type f -delete
      shift 2
      ;;
    drop)
      (($# >= 2)) || exit 2
      rm -f -- "$2" "$2.tmp"
      shift 2
      ;;
    *)
      echo "picture-copy.sh: no job named $1" >&2
      exit 2
      ;;
  esac
done
