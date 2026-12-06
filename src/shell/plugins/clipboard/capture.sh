#!/bin/bash
# capture.sh [text | image/<type>]: a copy as an entry of the clipboard's
# history, printed as a line of JSON for History.qml. The image watcher
# runs it at every image copied, the copy on stdin and its type as $1 (the
# text watcher runs nova-clipboard-capture, which `text` hands the copy to,
# as an older shell's watcher still may); with no argument, as the shell
# starts, it reads the clipboard itself, an image if it offers one. Nothing
# is printed for a copy an app marks as a password, nor for text over
# 1 MiB, which stays on the clipboard but would be held in the shell's
# memory and written out whole at every copy.

# No errexit: a copy that cannot be read or kept prints nothing, which the
# history takes as nothing copied.
set -uo pipefail

store=${XDG_STATE_HOME:-$HOME/.local/state}/nova/clipboard-images
mkdir -p "$store"

# picture_type: what an image's first bytes say it is.
# shellcheck source=../../Commons/picture-copy.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/../../Commons/picture-copy.sh"

offered=$(wl-paste --list-types 2>/dev/null || true)
[[ ${CLIPBOARD_STATE:-} == sensitive ]] && exit 0
grep -qx 'x-kde-passwordManagerHint' <<<"$offered" && exit 0

# The image on stdin, of type $1, kept in the store under its hash, when its
# first bytes are of that type: the shell shows the file as what its name
# says, and Qt takes one that is no such picture as what its bytes say, an
# SVG too, which can name a pipe that holds up the shell's pictures. The
# same image copied again keeps its file, touched, as prune-images.sh spares
# a file written in the last minute: its entry may still be on its way.
# That is done holding the folder's lock, which prune-images.sh holds while
# it deletes, so that a file it found old is not touched new just before
# it goes, nor touched back as an empty one just after (10 s at most, and
# then without it).
save_image() {
  local mime=$1 suffix=${1#image/} part kept
  [[ $suffix == jpeg ]] && suffix=jpg
  part=$(mktemp --tmpdir="$store" clipboard.XXXXXX) || return 0
  cat >"$part"
  if [[ ! -s $part || $(picture_type "$part") != "${mime#image/}" ]]; then
    rm -f "$part"
    return 0
  fi
  kept=$store/$(sha256sum "$part" | cut -d' ' -f1).$suffix
  {
    flock -w 10 9
    if [[ -e $kept ]]; then
      rm -f "$part"
      touch -- "$kept"
    else
      mv "$part" "$kept"
    fi
  } 9<"$store"
  # When, in seconds since 1970: the picker says it on the hours the bar
  # clock has as it shows it (ClipboardHistory.js).
  jq -cn --arg mime "$mime" --arg path "$kept" --argjson at "$(date +%s)" \
    '{type: "image", mime: $mime, path: $path, capturedAt: $at}'
}

# The text on stdin, decoded, as the text watcher has it decoded:
# nova-clipboard-capture (src/shell/clipboard) reads it as UTF-8, or as
# UTF-16 with a byte order mark or one that looks like UTF-16 without, and
# prints its entry, or nothing for a password or text over 1 MiB.
save_text() {
  nova-clipboard-capture text
}

case ${1:-} in
  text)
    save_text
    exit 0
    ;;
  image/*)
    save_image "$1"
    exit 0
    ;;
esac

for mime in image/png image/jpeg image/webp image/gif image/bmp image/tiff; do
  grep -qx "$mime" <<<"$offered" || continue
  timeout -k 1 2s wl-paste --type "$mime" 2>/dev/null | save_image "$mime"
  exit 0
done
if grep -q '^text/' <<<"$offered" || grep -qxE 'UTF8_STRING|STRING' <<<"$offered"; then
  wl-paste --type text --no-newline 2>/dev/null | save_text
fi
