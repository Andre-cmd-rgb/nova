#!/bin/bash

# Deletes the clipboard images no history entry names any more: dropped off
# the end of the history, removed from it, or cleared with it. The shell runs
# this with the paths its history holds, once an image leaves the history
# (and a minute later) and as it reads the history (History.qml). An image
# written in the last minute stays, since capture.sh writes the file before
# the shell adds its entry; capture.sh touches one it reuses for the same
# reason, and a part of one capture.sh is still writing (clipboard.XXXXXX)
# is no image's name. Those are found and deleted holding the folder's
# lock, which capture.sh takes to keep an image: one it reuses is either
# touched before they are found, and stays, or after they are gone, and is
# written anew. An image (its hash, then its type: <sha256>.<ext>) whose
# first bytes are not of the type its name says goes too, kept before
# capture.sh checked them: shown, Qt would take it as what its bytes say (an
# SVG, which can name a pipe).

set -euo pipefail

# shellcheck source=../../Commons/picture-copy.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/../../Commons/picture-copy.sh"

IMAGE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/nova/clipboard-images"
[[ -d $IMAGE_DIR ]] || exit 0

# By name, which is the image's hash: the directory a path was written under
# may be spelled another way since.
declare -A keep=()
for path in "$@"; do
  [[ -n ${path##*/} ]] && keep[${path##*/}]=1
done

exec 9<"$IMAGE_DIR"
flock -w 10 9 || exit 0
while IFS= read -r -d '' file; do
  [[ -n ${keep[${file##*/}]:-} ]] || rm -f -- "$file"
done < <(find "$IMAGE_DIR" -maxdepth 1 -type f -mmin +1 -print0)
exec 9<&-

while IFS= read -r -d '' file; do
  [[ ${file##*/} =~ ^[0-9a-f]{64}\.[a-z]+$ ]] || continue
  suffix=${file##*.}
  [[ $suffix == jpg ]] && suffix=jpeg
  [[ $(picture_type "$file" || true) == "$suffix" ]] || rm -f -- "$file"
done < <(find "$IMAGE_DIR" -maxdepth 1 -type f -print0)
