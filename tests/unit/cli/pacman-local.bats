#!/usr/bin/env bats

# nova-pacman-local: pacman's local database, read from its files, and the
# answers pacman -Q, -Qqd, -Qi's Depends On and -Qo would give. The database
# is the test's own, made here as pacman lays one out; pacman is never asked.

load ../test_helper

setup() {
  setup_scratch
  export NOVA_PACMAN_DB=$SCRATCH/local
  mkdir -p "$NOVA_PACMAN_DB"
  # shellcheck source=src/cli/nova-pacman-local
  source "$REPO_ROOT/src/cli/nova-pacman-local"
}

teardown() { teardown_scratch; }

# A package's folder, <name>-<version>, with its desc (its name, version
# and the reason it is installed, 1 for a dependency) and an empty list of
# files; depends and owns add to them.
package() { # name version [reason]
  local name=$1 version=$2 reason=${3:-} dir
  dir=$NOVA_PACMAN_DB/$name-$version
  mkdir -p "$dir"
  {
    printf '%%NAME%%\n%s\n\n%%VERSION%%\n%s\n\n' "$name" "$version"
    [[ -z $reason ]] || printf '%%REASON%%\n%s\n\n' "$reason"
  } >"$dir/desc"
  printf '%%FILES%%\n\n' >"$dir/files"
}

depends() { # name version dependency...
  local dir=$NOVA_PACMAN_DB/$1-$2
  shift 2
  { printf '%%DEPENDS%%\n'; printf '%s\n' "$@"; echo; printf '%%OPTDEPENDS%%\nzenity: dialogs\n\n'; } >>"$dir/desc"
}

owns() { # name version path...
  local dir=$NOVA_PACMAN_DB/$1-$2
  shift 2
  { printf '%%FILES%%\n'; printf '%s\n' "$@"; echo; } >"$dir/files"
}

@test "the database is where pacman.conf puts it: its DBPath, else under its RootDir" {
  package nova 2.0-1
  mkdir -p "$SCRATCH/db"
  mv "$NOVA_PACMAN_DB" "$SCRATCH/db/local"
  unset NOVA_PACMAN_DB
  export NOVA_PACMAN_CONF=$SCRATCH/pacman.conf
  printf '%s\n' '[options]' '#DBPath = /nowhere/' "RootDir = $SCRATCH/root/  # a comment" "DBPath   = $SCRATCH/db/" \
    'DBPath = /second/' '[core]' 'DBPath = /elsewhere/' >"$NOVA_PACMAN_CONF"
  [ "$(pacman_local_db)" = "$SCRATCH/db/local" ]
  [ "$(pacman_local_version nova)" = 2.0-1 ]
  printf '%s\n' '[options]' "RootDir = $SCRATCH/root" >"$NOVA_PACMAN_CONF"
  [ "$(pacman_local_db)" = "$SCRATCH/root/var/lib/pacman/local" ]
  printf '%s\n' '[options]' 'RootDir = /' >"$NOVA_PACMAN_CONF"
  [ "$(pacman_local_db)" = /var/lib/pacman/local ]
  printf '%s\n' '[options]' >"$NOVA_PACMAN_CONF"
  [ "$(pacman_local_db)" = /var/lib/pacman/local ]
  rm "$NOVA_PACMAN_CONF"
  [ "$(pacman_local_db)" = /var/lib/pacman/local ]
}

# Read in a command substitution, a failure there is the substitution's
# alone; a caller that runs it directly under set -e would end with it.
@test "no pacman.conf is no failure, even to a caller under set -e: the database is pacman's default" {
  unset NOVA_PACMAN_DB
  export NOVA_PACMAN_CONF=$SCRATCH/none/pacman.conf
  run bash -ec 'source "$1"; pacman_local_db; echo; echo went on' _ "$REPO_ROOT/src/cli/nova-pacman-local"
  [ "$status" -eq 0 ]
  [ "$output" = $'/var/lib/pacman/local\nwent on' ]
}

@test "the version installed, as pacman -Q says it, epoch and all" {
  package nova 1.0.0rc.17-1
  package nova-greeter 2.0-3
  package mesa 1:26.0.1-2
  [ "$(pacman_local_version nova)" = 1.0.0rc.17-1 ]
  [ "$(pacman_local_version nova-greeter)" = 2.0-3 ]
  [ "$(pacman_local_version mesa)" = 1:26.0.1-2 ]
}

@test "a name another begins with is not taken for it, and one not installed is no version" {
  package nova-greeter 2.0-3
  package nova-1 1.0-1
  run pacman_local_version nova
  [ "$status" -ne 0 ]
  [ "$output" = "" ]
  rm -rf "$NOVA_PACMAN_DB"
  run pacman_local_version nova-greeter
  [ "$status" -ne 0 ]
}

@test "the packages installed as a dependency, and only those" {
  package hwloc 2.12-1 1
  package nautilus 49.0-1 1
  package gimp 3.0-1
  package nova 1.0.0-1 0
  [ "$(pacman_local_dependencies | sort | tr '\n' ' ')" = "hwloc nautilus " ]
  rm -rf "$NOVA_PACMAN_DB"
  run pacman_local_dependencies
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "what a package depends on, without versions, and none of what it only may use" {
  package nova 1.0.0-1
  depends nova 1.0.0-1 'nautilus>=49' gum 'sh=5' 'libfoo.so<2'
  [ "$(pacman_local_depends nova | tr '\n' ' ')" = "nautilus gum sh libfoo.so " ]
  run pacman_local_depends gimp
  [ "$status" -ne 0 ]
}

@test "the owners of paths, among the packages named, as pacman -Qo would say" {
  package hwloc 2.12-1 1
  package gimp 3.0-1
  owns hwloc 2.12-1 usr/ usr/share/ usr/share/applications/ usr/share/applications/lstopo.desktop 'usr/share/applications/with space.desktop'
  owns gimp 3.0-1 usr/share/applications/gimp.desktop
  run pacman_local_owners hwloc gimp absent -- /usr/share/applications/lstopo.desktop /usr/share/applications/gimp.desktop \
    /usr/share/applications/none.desktop '/usr/share/applications/with space.desktop'
  [ "$status" -eq 0 ]
  [ "$(sort <<<"$output")" = "$(printf '%s\n' 'gimp /usr/share/applications/gimp.desktop' 'hwloc /usr/share/applications/lstopo.desktop' \
    'hwloc /usr/share/applications/with space.desktop')" ]
  # Only the lists of the packages named are read.
  run pacman_local_owners gimp -- /usr/share/applications/lstopo.desktop
  [ "$output" = "" ]
  # A folder is the package's as its list writes it, with a / at its end.
  run pacman_local_owners hwloc -- /usr/share/applications/
  [ "$output" = "hwloc /usr/share/applications/" ]
  run pacman_local_owners hwloc --
  [ "$output" = "" ]
}
