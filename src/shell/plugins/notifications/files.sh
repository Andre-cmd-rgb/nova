#!/bin/bash
# files.sh <job> <arguments>: the notification service's files, one job at a
# time in the order the service asks. In Nova's state folder,
#
#   notifications/              a JSON file for each toast on screen
#   notifications/history/      the files of the toasts gone, newest <limit>
#   notifications/images/       copies of their pictures, <stem>-<role>
#
# where a file is named <stem>.json, its toast's time and id; and in Nova's
# runtime folder, <commands>, $XDG_RUNTIME_DIR/nova/notifications/, what the
# toasts run (Commands.qml): a sender's file under the name its hint gives,
# 32 hex digits, until a toast claims it as <stem>.json.
#
#   show <dir> <images> <name> <json> [<from> <to>]...   a toast's file
#   forget <dir> <images> <commands> <stem>              a toast's files gone
#   archive <dir> <history> <images> <commands> <name> <limit>
#                                                        moved to the history
#   record <history> <images> <commands> <name> <json> <limit> [<from> <to>]...
#                                                        written there at once
#   claim <commands> <name> <stem>                       a sender's file, now
#                                                        toast <stem>'s
#   unclaim <commands> <stem>                            toast <stem>'s gone
#   sweep <dir> <history> <images> <commands>            what no file names
#   read <dir>                                           the files, a line each

# No errexit: a job does what it can of its files (a picture that cannot be
# copied, a file a restart took first); the service never waits on its status.
set -uo pipefail
# The toasts' words and pictures are the user's alone to read.
umask 077

# The shell's one copy of a picture another program names (copy <from> <to>).
# shellcheck source=../../Commons/picture-copy.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/../../Commons/picture-copy.sh"

# The room a toast shows a picture in, pixels a side: its badge is 40 px,
# 120 at a scale of 3, and type and spacing may be set larger.
TOAST_ROOM=256

# The pictures <from>, copied to <to>, saying "ok <to>" or "no <to>" for
# each (Notes.refusedCopies). A sender names the file, which may grow, block,
# be a pipe or an SVG that names one: nova-picture-copy takes a regular file
# alone, read within 1 s and 5 MiB at most, as a picture that names no other
# file (an SVG drawn as a PNG), for a toast's room (one past twice it a side
# drawn no larger, one past 16384 by 16384 refused), and only then does it
# take the copy's place.
copies() {
  while (($# >= 2)); do
    if copy "$1" "$2" "$TOAST_ROOM"; then echo "ok $2"; else echo "no $2"; fi
    shift 2
  done
}

# The history down to its newest <limit> files, with their copies and what
# they run. The names sort by the time they start with.
trim() { # history images commands limit
  local stale
  # lint-patterns: pipefail head -n -<count> reads to the end, to leave the last lines out
  ls -1 "$1" 2>/dev/null | sort -n | head -n "-$4" | while IFS= read -r stale; do
    rm -f "$1/$stale" "$2/${stale%.json}"-*
    [[ -z $3 ]] || rm -f "$3/$stale"
  done
}

job=$1
shift
case $job in
  show)
    mkdir -p "$1" "$2" || exit 0
    dir=$1 json=$4 name=$3
    shift 4
    copies "$@"
    printf '%s\n' "$json" >"$dir/$name"
    ;;
  forget)
    rm -f "$1/$4.json" "$2/$4"-*
    [[ -z $3 ]] || rm -f "$3/$4.json"
    ;;
  archive)
    mkdir -p "$2" || exit 0
    # A toast replayed from the history has no file here, nor has the one
    # saying the history is empty.
    mv -f "$1/$5" "$2/$5" 2>/dev/null || exit 0
    trim "$2" "$3" "$4" "$6"
    ;;
  record)
    mkdir -p "$1" "$2" || exit 0
    history=$1 images=$2 commands=$3 name=$4 json=$5 limit=$6
    shift 6
    copies "$@"
    printf '%s\n' "$json" >"$history/$name" || exit 0
    trim "$history" "$images" "$commands" "$limit"
    ;;
  claim)
    # The names as the service checked them: neither can lead out of the
    # folder. A replacement's file takes the place of the one before.
    [[ -n $1 && $2 =~ ^[0-9a-f]{32}$ && $3 =~ ^[0-9]+-[0-9]+$ ]] || exit 0
    mv -f -- "$1/$2" "$1/$3.json" 2>/dev/null || true
    ;;
  unclaim)
    [[ -n $1 && $2 =~ ^[0-9]+-[0-9]+$ ]] || exit 0
    rm -f -- "$1/$2.json"
    ;;
  sweep)
    # A restart can end a job between its copies and its file; a copy cut
    # short is left in a folder of its job's own (.copy.*), or by a Nova
    # before as .tmp. The copies are the user's alone, and each a picture
    # that names no other file: a Nova before left them readable by all, and
    # kept an SVG as it was sent.
    chmod 700 -- "$3" 2>/dev/null
    find "$3" -mindepth 1 -maxdepth 1 -name '.copy.*' -type d -exec rm -rf -- {} + 2>/dev/null
    for image in "$3"/*; do
      [[ -e $image ]] || continue
      [[ $image == *.tmp || ! -f $image ]] && { rm -f -- "$image"; continue; }
      picture_type "$image" >/dev/null || { rm -f -- "$image"; continue; }
      chmod 600 -- "$image"
      name=${image##*/}
      name=${name%-*}
      [[ -e $1/$name.json || -e $2/$name.json ]] || rm -f "$image"
    done
    [[ -n $4 ]] || exit 0
    # What no toast's file names, and a sender's file no toast claimed within
    # a minute: the shell was away, or the call failed.
    for kept in "$4"/*.json; do
      [[ -e $kept ]] || continue
      name=${kept##*/}
      [[ -e $1/$name || -e $2/$name ]] || rm -f -- "$kept"
    done
    find "$4" -maxdepth 1 -type f -regextype posix-extended -regex '.*/[0-9a-f]{32}' -mmin +1 -delete 2>/dev/null || true
    ;;
  read)
    # awk, not cat: a file a crash left without its last newline is not
    # joined to the next one's line.
    awk 1 "$1"/*.json 2>/dev/null || true
    ;;
esac
