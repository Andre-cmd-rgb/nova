#!/bin/bash
# The folders of pictures a person added to the backgrounds, each a link in
# ~/.config/nova/backgrounds, made here or by hand:
#
#   folders.sh list <folder>   the pictures in any folder
#   folders.sh added           the names of the folders added
#   folders.sh added <name>    the pictures in one of them
#   folders.sh add             asks for a folder, adds it, its pictures
#   folders.sh remove <name>   takes its link away; the folder stays
#
# A folder may be on a drive that hangs: each is given 20 s.
#
# A picture is a line as the picker takes its rows (ImagePickerModel.js):
# its path, its thumbnail's (the same: the picker shows a copy, drawn smaller,
# Commons/Pictures.qml) and the name of the added folder it is in.
set -uo pipefail

added=${XDG_CONFIG_HOME:-$HOME/.config}/nova/backgrounds

pictures() { # folder [name]
  local file
  [[ $1 != *[$'\t\n']* ]] || return 0
  timeout -k 1 20 find -L "${1%/}/" -maxdepth 1 -type f ! -name $'*[\t\n]*' -regextype posix-extended \
    -iregex '.*\.(jpe?g|png|gif|webp|svg)' 2>/dev/null | sort | while IFS= read -r file; do
    printf '%s\t%s\t%s\n' "$file" "$file" "${2-}"
  done
}

ask() {
  local folder status
  folder=$(nova-file-picker --title 'Add a Folder of Pictures' --accept 'Add Folder' --directory --pictures 2>/dev/null)
  status=$?
  if ((status == 2)); then # it cannot ask for a folder: any picture in it will do
    folder=$(nova-file-picker --title 'Choose Any Picture in the Folder' --accept 'Add Folder' --images --pictures) &&
      folder=$(dirname -- "$folder")
  fi
  [[ -d $folder ]] && readlink -f -- "$folder"
}

case ${1-} in
  list) pictures "${2-}" ;;
  added)
    if [[ -n ${2-} ]]; then
      pictures "$(timeout -k 1 20 readlink -f -- "$added/$2")" "$2"
    else
      for folder in "$added"/*; do
        [[ ! -L $folder ]] || printf '%s\n' "${folder##*/}"
      done
    fi
    ;;
  add)
    folder=$(ask) || exit 1
    found=$(pictures "$folder")
    [[ -n $found ]] || { echo "No pictures in ${folder##*/}" >&2; exit 1; }
    mkdir -p -- "$added"
    base=${folder##*/}
    name=$base
    for ((n = 2; ; n++)); do
      [[ $(readlink -f -- "$added/$name") == "$folder" ]] && break
      [[ -e $added/$name || -L $added/$name ]] || { ln -s -- "$folder" "$added/$name"; break; }
      name="$base $n"
    done
    pictures "$folder" "$name"
    ;;
  remove) [[ -n ${2-} && $2 != */* && -L $added/$2 ]] && rm -- "$added/$2" ;;
  *) sed -n '2,/^set /p' "$0" | sed '$d; s/^# \{0,1\}//' >&2; exit 2 ;;
esac
