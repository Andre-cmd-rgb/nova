#!/bin/bash
# The shell's services/hidden-entries.sh as it was until 12-07, when
# nova-app-library (src/shell/app-library) took its place, kept as it was for
# app-library-parity-test.qml, which runs both on the same tree. What it said
# of itself:
#
# Two lists of desktop entries, from one read of them, a line each:
#
#   hidden <id>    an entry this desktop does not list: one marked Hidden or
#                  NoDisplay, one whose OnlyShowIn names none of the desktops
#                  in $1 (a colon-separated list, as XDG_CURRENT_DESKTOP), one
#                  whose NotShowIn names one of them, and a helper (below)
#   discrete <id>  an entry that asks to run on the discrete GPU:
#                  PrefersNonDefaultGPU=true, or KDE's older
#                  X-KDE-RunOnDiscreteGpu=true
#
# Only the [Desktop Entry] section counts. An ID is the file's path under its
# applications directory, with / as -. The first directory to have it wins,
# whatever the later ones say: the user's ~/.local/share, then $XDG_DATA_DIRS
# in order, then the Nix profile. AppLibrary runs this whenever the installed
# apps change; one awk reads all the files, each once.

# No errexit: a folder that is not there, or a file that cannot be read, is
# in neither list; the rest are still listed.
set -uo pipefail

desktops=${1:-}

declare -A seen
files=()
ids=()

# The .desktop files under <dir>, in sorted order, whose ID no earlier file
# has taken: files, and links to files, which is how Flatpak exports its.
collect() {
  local dir=$1 file id
  [[ -d $dir ]] || return
  while IFS= read -r -d '' file; do
    id=${file#"$dir"/}
    id=${id%.desktop}
    id=${id//\//-}
    [[ -n ${seen[$id]+set} ]] && continue
    seen[$id]=1
    files+=("$file")
    ids+=("$id")
  done < <(find "$dir" -name '*.desktop' \( -type f -o -xtype f \) -print0 2>/dev/null | sort -z)
}

collect "$HOME/.local/share/applications"
IFS=":" read -ra data_dirs <<< "${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
for data_dir in "${data_dirs[@]}"; do
  collect "$data_dir/applications"
done
collect "$HOME/.nix-profile/share/applications"

(( ${#files[@]} > 0 )) || exit 0

# A helper is an entry of a package that came in only because another app
# needs it: pacman installed it as a dependency, and not one of Nova's own.
# A library's own viewer or test program is one: a tool nobody installed and
# nobody means to open. An app installed by
# name, from the App Center or with pacman -S, is shown; so are Flatpaks and
# the user's own entries, which no package owns. The entries of the packages
# Nova depends on are Nova's choice, made in launcher.hides. When pacman's
# database has no nova (as while pacman updates the nova package, whose
# folder is gone until its files are in), no helper is hidden: else Files
# and Nova's other apps, all dependencies, would leave the menu. The
# database's files are read (nova-pacman-local), not pacman asked, which
# starts seven programs of gpg's each time; and only the lists of the
# packages that could be a helper's, not every package's.
helpers() {
  local lib=${NOVA_PACMAN_LOCAL:-/usr/lib/nova/nova-pacman-local}
  [[ -r $lib ]] || return 0
  # shellcheck source=src/cli/nova-pacman-local
  source "$lib"
  local file package
  # Each with a value: under set -u, ${#a[@]} of an array never given one
  # ends the script, as it would with no package a dependency.
  local -A at_path=() dependency=() nova=()
  local -a candidates=()
  local -i at
  for ((at = 0; at < ${#files[@]}; at++)); do at_path[${files[at]}]=$at; done
  while IFS= read -r package; do [[ -z $package ]] || dependency[$package]=1; done < <(pacman_local_dependencies)
  ((${#dependency[@]})) || return 0
  while IFS= read -r package; do [[ -z $package ]] || nova[$package]=1; done < <(pacman_local_depends nova)
  ((${#nova[@]})) || return 0
  for package in "${!dependency[@]}"; do [[ -n ${nova[$package]+set} ]] || candidates+=("$package"); done
  ((${#candidates[@]})) || return 0
  # "<package> <file>", a line for each file one of them owns.
  while read -r package file; do
    [[ -n ${at_path[$file]+set} ]] || continue
    at=${at_path[$file]}
    [[ -z ${hidden_at[$at]+set} ]] || continue
    hidden_at[$at]=1
    printf 'hidden %s\n' "${ids[at]}"
  done < <(pacman_local_owners "${candidates[@]}" -- "${files[@]}")
}

# awk prints, for each file it picks, which list and the file's place in the
# list of files, which gives its ID. It reads the files itself with getline,
# all in BEGIN, so that a file it cannot open is simply in neither list rather
# than the end of the scan.
declare -A hidden_at
while read -r list at; do
  [[ $list != hidden ]] || hidden_at[$((at - 1))]=1
  printf '%s %s\n' "$list" "${ids[at - 1]}"
done < <(awk -v desktops="$desktops" '
  # Whether the ;-separated <list> names one of the desktops.
  function names_desktop(list,   count, entries, i, j) {
    count = split(list, entries, ";")
    for (i = 1; i <= ndesktops; i++) {
      if (desktop[i] == "") continue
      for (j = 1; j <= count; j++) if (entries[j] == desktop[i]) return 1
    }
    return 0
  }
  # Prints the lists the file at <at> is in.
  function read_entry(file, at,   line, inside, hidden, only, notin, prefers, eq, key, value) {
    while ((getline line < file) > 0) {
      # NUL bytes are dropped, as bash does when it reads a line.
      gsub(/\0/, "", line)
      sub(/\r$/, "", line)
      if (line ~ /^\[.*\]$/) { inside = line == "[Desktop Entry]"; continue }
      eq = index(line, "=")
      if (!inside || !eq) continue
      key = substr(line, 1, eq - 1)
      value = substr(line, eq + 1)
      if (key == "Hidden" || key == "NoDisplay") { if (value == "true") hidden = 1 }
      else if (key == "OnlyShowIn") only = value
      else if (key == "NotShowIn") notin = value
      else if ((key == "PrefersNonDefaultGPU" || key == "X-KDE-RunOnDiscreteGpu") && value == "true") prefers = 1
    }
    close(file)
    if (hidden || (only != "" && !names_desktop(only)) || (notin != "" && names_desktop(notin))) print "hidden", at
    if (prefers) print "discrete", at
  }
  BEGIN {
    ndesktops = split(desktops, desktop, ":")
    for (at = 1; at < ARGC; at++) read_entry(ARGV[at], at)
    exit
  }
' "${files[@]}" 2>/dev/null)

helpers
