#!/usr/bin/env bats

# nova-user-dir: where user-dirs.dirs puts a user folder, read and never run;
# and --publish, which moves a file into one without going over anything
# there, a file, a folder or a link.

load ../test_helper

setup() {
  setup_scratch
  export HOME=$SCRATCH/home
  unset XDG_CONFIG_HOME
  mkdir -p "$HOME/.config" "$SCRATCH/own" "$SCRATCH/into"
}

teardown() {
  teardown_scratch
}

dir() { "$REPO_ROOT/src/cli/bin/nova-user-dir" "$@"; }

dirs_file() { # lines
  printf '%s\n' "$@" >"${XDG_CONFIG_HOME:-$HOME/.config}/user-dirs.dirs"
}

@test "a folder as xdg-user-dirs-update writes it: under the home, the home itself, or a whole path" {
  # shellcheck disable=SC2016 # $HOME is user-dirs.dirs' own
  dirs_file '# a comment' 'XDG_PICTURES_DIR="$HOME/Bilder"' 'XDG_VIDEOS_DIR="/data/Videos"' 'XDG_DESKTOP_DIR="$HOME/"' 'XDG_DOWNLOAD_DIR=$HOME/Down'
  [ "$(dir PICTURES)" = "$HOME/Bilder" ]
  [ "$(dir VIDEOS)" = /data/Videos ]
  [ "$(dir DESKTOP)" = "$HOME" ]
  [ "$(dir DOWNLOAD)" = "$HOME/Down" ]
  # One not named, or no file: the folder of its usual name.
  [ "$(dir MUSIC)" = "$HOME/Music" ]
  rm "$HOME/.config/user-dirs.dirs"
  [ "$(dir PICTURES)" = "$HOME/Pictures" ]
}

@test "the last line for a folder counts, in the home and the config folder given" {
  mkdir -p "$SCRATCH/other/.config" "$SCRATCH/config"
  # shellcheck disable=SC2016
  printf 'XDG_DOWNLOAD_DIR="$HOME/First"\nXDG_DOWNLOAD_DIR="$HOME/Second"\n' >"$SCRATCH/other/.config/user-dirs.dirs"
  [ "$(dir DOWNLOAD "$SCRATCH/other")" = "$SCRATCH/other/Second" ]
  # shellcheck disable=SC2016
  echo 'XDG_DOWNLOAD_DIR="$HOME/Third"' >"$SCRATCH/config/user-dirs.dirs"
  [ "$(XDG_CONFIG_HOME=$SCRATCH/config dir DOWNLOAD "$SCRATCH/other")" = "$SCRATCH/other/Third" ]
}

@test "the file is read, never run: a command in it is a value that counts as none, or text in a path" {
  # shellcheck disable=SC2016
  dirs_file "XDG_PICTURES_DIR=\"\$(touch $SCRATCH/ran)\"" 'XDG_VIDEOS_DIR=`touch '"$SCRATCH"'/ran2`' \
    "touch $SCRATCH/ran3" 'XDG_MUSIC_DIR="relative/Music"' 'XDG_DOCUMENTS_DIR="$HOME/$(id)"'
  [ "$(dir PICTURES)" = "$HOME/Pictures" ]
  [ "$(dir VIDEOS)" = "$HOME/Videos" ]
  [ "$(dir MUSIC)" = "$HOME/Music" ]
  # shellcheck disable=SC2016
  [ "$(dir DOCUMENTS)" = "$HOME/\$(id)" ]
  [ ! -e "$SCRATCH/ran" ] && [ ! -e "$SCRATCH/ran2" ] && [ ! -e "$SCRATCH/ran3" ]
}

@test "a folder it does not know, or words it does not take, are a usage error" {
  run dir LOGS
  [ "$status" -eq 2 ]
  run dir
  [ "$status" -eq 2 ]
  run dir --publish a b
  [ "$status" -eq 2 ]
}

# What in <folder>... reads user-dirs.dirs other than through nova-user-dir:
# a line that sources it; xdg-user-dir, which sources it; and a shell script
# that names it outside a comment (f=~/.config/user-dirs.dirs; . "$f"),
# nova-user-dir itself aside.
reads_user_dirs() { # folder...
  local file
  grep -rnE '(^|[;&|[:space:]])(source|\.)[[:space:]]+[^#]*user-dirs\.dirs' "$@" || true
  grep -rnE '(^|[^-[:alnum:]_.])xdg-user-dir([^-[:alnum:]_]|$)' "$@" || true
  while IFS= read -r file; do
    [[ $file != */src/cli/bin/nova-user-dir ]] || continue
    if [[ $file == *.sh || $file == *.bash ]] || head -n 1 -- "$file" | grep -qE '^#!.*(bash|sh)([[:space:]]|$)'; then
      echo "$file: names user-dirs.dirs"
    fi
  done < <(grep -rlE '^[^#]*user-dirs\.dirs' "$@")
}

# Nova's scripts read user-dirs.dirs through nova-user-dir alone: sourced, the
# file runs as a script, and a Flatpak given ~/.config may write it.
@test "no script of Nova's sources user-dirs.dirs, or runs xdg-user-dir, which does" {
  # Each way is caught, and nothing else.
  mkdir "$SCRATCH/plant"
  printf '#!/bin/bash\n. "$HOME/.config/user-dirs.dirs"\n' >"$SCRATCH/plant/sourced"
  printf '#!/bin/bash\npictures=$(xdg-user-dir PICTURES)\n' >"$SCRATCH/plant/asked"
  printf '#!/bin/sh\nf=${XDG_CONFIG_HOME:-~/.config}/user-dirs.dirs\n. "$f"\n' >"$SCRATCH/plant/named"
  printf '#!/bin/bash\n# user-dirs.dirs, read by nova-user-dir\nxdg-user-dirs-update\n' >"$SCRATCH/plant/fine"
  printf 'fs::read_to_string(config.join("user-dirs.dirs"))\n' >"$SCRATCH/plant/fine.rs"
  run reads_user_dirs "$SCRATCH/plant"
  [ "$(cut -d: -f1 <<<"$output" | sort -u | sed 's|.*/||')" = "$(printf '%s\n' asked named sourced)" ]
  run reads_user_dirs "$REPO_ROOT/src" "$REPO_ROOT/data" "$REPO_ROOT/installer" "$REPO_ROOT/tools"
  [ -z "$output" ]
}

@test "--publish moves a file in under its name, and says where" {
  echo shot >"$SCRATCH/own/shot.png"
  run dir --publish "$SCRATCH/own/shot.png" "$SCRATCH/into" shot.png
  [ "$status" -eq 0 ]
  [ "$output" = "$SCRATCH/into/shot.png" ]
  [ "$(cat "$SCRATCH/into/shot.png")" = shot ]
  [ ! -e "$SCRATCH/own/shot.png" ]
}

@test "--publish never goes over a file, a link or a folder there: the next free name" {
  echo 'my notes' >"$SCRATCH/victim"
  echo mine >"$SCRATCH/into/shot.png"
  ln -s "$SCRATCH/victim" "$SCRATCH/into/shot-2.png"
  ln -s "$SCRATCH/nowhere" "$SCRATCH/into/shot-3.png"
  mkdir "$SCRATCH/into/shot-4.png"
  echo shot >"$SCRATCH/own/shot.png"
  run dir --publish "$SCRATCH/own/shot.png" "$SCRATCH/into" shot.png
  [ "$status" -eq 0 ]
  [ "$output" = "$SCRATCH/into/shot-5.png" ]
  [ "$(cat "$SCRATCH/into/shot-5.png")" = shot ]
  [ "$(cat "$SCRATCH/into/shot.png")" = mine ]
  [ "$(cat "$SCRATCH/victim")" = 'my notes' ]
  [ ! -e "$SCRATCH/nowhere" ]
  [ -z "$(ls -A "$SCRATCH/into/shot-4.png")" ]
  # A name with no extension gets its number at the end, a tarball's before
  # both of its.
  echo a >"$SCRATCH/own/notes"
  echo b >"$SCRATCH/into/notes"
  [ "$(dir --publish "$SCRATCH/own/notes" "$SCRATCH/into" notes)" = "$SCRATCH/into/notes-2" ]
  echo a >"$SCRATCH/own/report.tar.gz"
  echo b >"$SCRATCH/into/report.tar.gz"
  [ "$(dir --publish "$SCRATCH/own/report.tar.gz" "$SCRATCH/into" report.tar.gz)" = "$SCRATCH/into/report-2.tar.gz" ]
}

# An app given the folder that puts files at every name it will try: the
# screenshot was lost.
@test "--publish with the names to -100 taken tries -100, then a name no app can foresee" {
  local n
  echo mine >"$SCRATCH/into/shot.png"
  for ((n = 2; n <= 99; n++)); do echo mine >"$SCRATCH/into/shot-$n.png"; done
  echo shot >"$SCRATCH/own/shot.png"
  [ "$(dir --publish "$SCRATCH/own/shot.png" "$SCRATCH/into" shot.png)" = "$SCRATCH/into/shot-100.png" ]
  echo shot >"$SCRATCH/own/shot.png"
  run dir --publish "$SCRATCH/own/shot.png" "$SCRATCH/into" shot.png
  [ "$status" -eq 0 ]
  [[ $output =~ ^$SCRATCH/into/shot-[0-9a-f]{8}\.png$ ]]
  [ "$(cat "$output")" = shot ]
  [ "$(cat "$SCRATCH/into/shot-100.png")" = shot ]
}

@test "--publish across file systems copies into a file it makes, not through a link" {
  # /dev/shm is a tmpfs of its own, as $XDG_RUNTIME_DIR is beside a home;
  # every Linux has one, CI's container too, so none is a failure, not a skip.
  [[ -d /dev/shm && -w /dev/shm ]]
  [ "$(stat -f -c %i /dev/shm)" != "$(stat -f -c %i "$SCRATCH")" ] || [ "$(stat -c %d /dev/shm)" != "$(stat -c %d "$SCRATCH")" ]
  local own
  own=$(mktemp -d /dev/shm/user-dir.XXXXXX)
  echo shot >"$own/shot.png"
  # A private file stays private (nova doctor's report), and keeps its time.
  chmod 600 "$own/shot.png"
  touch -d '2026-01-02 03:04:05' "$own/shot.png"
  echo 'my notes' >"$SCRATCH/victim"
  ln -s "$SCRATCH/victim" "$SCRATCH/into/shot.png"
  run dir --publish "$own/shot.png" "$SCRATCH/into" shot.png
  local left
  left=$(ls -A "$own")
  rm -rf "$own"
  [ "$status" -eq 0 ]
  [ "$output" = "$SCRATCH/into/shot-2.png" ]
  [ "$(cat "$SCRATCH/into/shot-2.png")" = shot ]
  [ "$(stat -c '%a %y' "$SCRATCH/into/shot-2.png")" = "600 2026-01-02 03:04:05.000000000 $(date -d '2026-01-02 03:04:05' +%z)" ]
  [ -z "$left" ]
  [ "$(cat "$SCRATCH/victim")" = 'my notes' ]
}

@test "--publish into a folder it cannot write fails, and leaves the file" {
  echo shot >"$SCRATCH/own/shot.png"
  run dir --publish "$SCRATCH/own/shot.png" "$SCRATCH/nowhere" shot.png
  [ "$status" -eq 1 ]
  [[ $output == *"could not put shot.png into $SCRATCH/nowhere"* ]]
  [ -f "$SCRATCH/own/shot.png" ]
}

# Across file systems: the rename refused, as mv --no-copy refuses one there,
# before anything is written.
cross_device_mv() {
  mkdir -p "$SCRATCH/bin"
  cat >"$SCRATCH/bin/mv" <<'STUB'
#!/bin/bash
echo "mv $*" >>"$SCRATCH/mv.log"
# Another publish of the same name makes it now, once.
if [[ -e $SCRATCH/theirs ]]; then /usr/bin/mv -- "$SCRATCH/theirs" "${*: -1}"; fi
echo "mv: cannot move '${*: -2:1}' to '${*: -1}': Invalid cross-device link" >&2
exit 1
STUB
  chmod +x "$SCRATCH/bin/mv"
}

# A recording of gigabytes into a full Videos on another disk: every name
# was tried, and the recording copied each time.
@test "--publish stops at a failure that is no taken name, and takes away the part of its copy" {
  cross_device_mv
  cat >"$SCRATCH/bin/cat" <<'STUB'
#!/bin/bash
# The disk full: part of the copy written.
echo "cat $*" >>"$SCRATCH/cat.log"
/usr/bin/head -c 4096 /dev/zero
echo "cat: write error: No space left on device" >&2
exit 1
STUB
  chmod +x "$SCRATCH/bin/cat"
  echo recording >"$SCRATCH/own/rec.mp4"
  PATH=$SCRATCH/bin:$PATH run dir --publish "$SCRATCH/own/rec.mp4" "$SCRATCH/into" rec.mp4
  [ "$status" -eq 1 ]
  [ "$output" = "nova-user-dir: could not put rec.mp4 into $SCRATCH/into: No space left on device" ]
  [ "$(wc -l <"$SCRATCH/cat.log")" -eq 1 ]
  # mv only renames: a copy of mv's would be a part it left.
  [ "$(grep -c -- ' --no-copy ' "$SCRATCH/mv.log")" -eq "$(wc -l <"$SCRATCH/mv.log")" ]
  [ "$(cat "$SCRATCH/own/rec.mp4")" = recording ]
  [ -z "$(ls -A "$SCRATCH/into")" ]
}

# Two publishes of one name at once, the first failing before its copy:
# what it took away as a part of its copy was the second's file.
@test "--publish takes away only a copy of its own, never a file another publish made meanwhile" {
  cross_device_mv
  echo theirs >"$SCRATCH/theirs"
  echo ours >"$SCRATCH/own/rec.mp4"
  PATH=$SCRATCH/bin:$PATH run dir --publish "$SCRATCH/own/rec.mp4" "$SCRATCH/into" rec.mp4
  [ "$(cat "$SCRATCH/into/rec.mp4")" = theirs ]
  [ "$status" -eq 0 ]
  [ "$output" = "$SCRATCH/into/rec-2.mp4" ]
  [ "$(cat "$SCRATCH/into/rec-2.mp4")" = ours ]
  [ ! -e "$SCRATCH/own/rec.mp4" ]
}

@test "--publish across file systems, the copy failing: one try, and no part of it left" {
  # Real mv, a write it cannot finish (a file size limit stands in for a
  # full disk): GNU mv leaves what it wrote, which a name taken is not.
  [[ -d /dev/shm && -w /dev/shm ]]
  [ "$(stat -f -c %i /dev/shm)" != "$(stat -f -c %i "$SCRATCH")" ] || [ "$(stat -c %d /dev/shm)" != "$(stat -c %d "$SCRATCH")" ]
  local own
  own=$(mktemp -d /dev/shm/user-dir.XXXXXX)
  head -c 200000 /dev/zero >"$own/rec.mp4"
  run bash -c 'trap "" XFSZ; ulimit -f 50; "$@"' _ "$REPO_ROOT/src/cli/bin/nova-user-dir" --publish "$own/rec.mp4" "$SCRATCH/into" rec.mp4
  local kept
  kept=$(stat -c %s "$own/rec.mp4")
  rm -rf "$own"
  [ "$status" -eq 1 ]
  [[ $output == *"could not put rec.mp4 into $SCRATCH/into"* ]]
  [ "$kept" -eq 200000 ]
  [ -z "$(ls -A "$SCRATCH/into")" ]
}
