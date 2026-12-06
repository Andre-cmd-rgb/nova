#!/bin/bash
# list.sh <folders>: the images in the folders, given one per line, for the
# image picker: a path per line, sorted, each folder's own pictures and not
# those of folders inside it. A folder that is not there is skipped. The
# picker shows a copy of each, drawn smaller when it is large
# (Commons/Pictures.qml): a file here may still be a pipe by the time it is
# shown, or an SVG naming one. nova-theme, which sends its own rows, brings
# thumbnails; one that is a file in its thumbnails folder, by the name it
# gives, is shown as it is (Commons/ThemeThumbnails.js), any other from a
# copy.

# No errexit: a folder that cannot be read whole still gives what it could,
# and the folders after it theirs.
set -uo pipefail

mapfile -t folders <<<"${1:-}"
for folder in "${folders[@]}"; do
  [[ -d $folder ]] || continue
  find -L "$folder" -maxdepth 1 -type f -regextype posix-extended -iregex '.*\.(jpe?g|png|gif|webp|svg)' -print0 2>/dev/null
done | sort -z | tr '\0' '\n'
