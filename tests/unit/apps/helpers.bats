#!/usr/bin/env bats

# The App Center's small helpers, with stand-ins for what they ask.

load ../test_helper

setup() {
  setup_scratch
  export CALLS=$SCRATCH/calls HOME=$SCRATCH/home
  export FLATPAK_SYSTEM_DIR=$SCRATCH/system NOVA_APPS_SWCATALOG=$SCRATCH/swcatalog
  mkdir -p "$SCRATCH/bin" "$HOME" "$SCRATCH/swcatalog/xml"
  : >"$CALLS"
  export PATH=$SCRATCH/bin:$REPO_ROOT/src/apps/bin:$PATH
}

teardown() { teardown_scratch; }

stub() { # name body
  printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

@test "installed: whose each app is, what nothing needs, what Nova does, what is missing" {
  touch "$SCRATCH/swcatalog/xml/extra.xml.gz"
  stub flatpak 'case $* in
    *--app*) printf "org.gimp.GIMP\tsystem\t3.2\norg.x.Y\tuser\t\n" ;;
    *--runtime*) echo org.gnome.Platform/x86_64/51 ;;
    remotes*) echo flathub ;;
  esac'
  stub pacman 'case $1 in
    -Q) printf "foot 1.2-1\nkrita 5-1\n" ;;
    -Qqtt) echo krita ;;
    -Qi) printf "Name            : nova\nDepends On      : hyprland  foot>=1.0\n                  quickshell\nOptional Deps   : None\n" ;;
  esac'
  stub paru ''
  stub nova-cmd-default-browser 'echo firefox.desktop'
  run nova-apps-installed
  [ "$status" -eq 0 ]
  [ "$output" = '{"flatpak":[{"app":"org.gimp.GIMP","scope":"system","version":"3.2"},{"app":"org.x.Y","scope":"user","version":""}],"runtimes":["org.gnome.Platform/x86_64/51"],"pacman":{"foot":"1.2-1","krita":"5-1"},"leaves":["krita"],"nova":["hyprland","foot","quickshell"],"helper":"paru","browser":true,"missing":[]}' ]
  # A flatpak without Flathub, no list of Arch's apps, and no browser.
  stub flatpak ''
  stub nova-cmd-default-browser 'exit 1'
  rm "$SCRATCH/swcatalog/xml/extra.xml.gz"
  [ "$(nova-apps-installed | jq -c '[.browser, .missing]')" = '[false,["flathub","list"]]' ]
}

@test "refresh: once a day, for whoever has Flathub" {
  stub flatpak 'case $* in
    "remotes --system"*) echo flathub ;;
    update*) echo "flatpak $*" >>"$CALLS" ;;
  esac'
  stub nova-apps-catalog ''
  run nova-apps-refresh
  [ "$output" = updated ]
  grep -qx 'flatpak update --system --appstream flathub' "$CALLS"
  local stamp
  stamp=$SCRATCH/system/appstream/flathub/$(uname -m)/.timestamp
  mkdir -p "${stamp%/*}"
  touch "$stamp"
  run nova-apps-refresh
  [[ $status == 0 && -z $output ]]
  touch -d '2 days ago' "$stamp"
  run nova-apps-refresh
  [ "$output" = updated ]
  stub flatpak 'case $* in "remotes --system"*) echo flathub ;; *) exit 1 ;; esac'
  run nova-apps-refresh
  [ "$status" -eq 1 ]
}

@test "facts: what a package brings with it, or its own size once it is here" {
  stub pacman 'case "$1 $*" in
    "-Q "*) [[ -e $SCRATCH/here ]] ;;
    "-Qi "*) printf "Name : gimp\nInstalled Size  : 2.00 MiB\n" ;;
    "-Sp "*) printf "%s\n" gimp gegl ;;
    "-Si "*gone*) exit 1 ;;
    "-Si "*) printf "Name            : gimp\nDownload Size   : 1.50 MiB\nInstalled Size  : 2.00 MiB\n\nName            : gegl\nDownload Size   : 512.00 KiB\nInstalled Size  : 1.00 MiB\n\nName            : gimp\nDownload Size   : 9.00 MiB\n" ;;
  esac'
  [ "$(nova-apps-facts repo gimp gone)" = '{"download":2097152,"installed":3145728}' ]
  touch "$SCRATCH/here"
  [ "$(nova-apps-facts repo gimp)" = '{"download":0,"installed":2097152}' ]
}

@test "facts: what an app's sandbox lets through" {
  sandbox() { # filesystems shared devices [bus-policy [socket]]
    printf '[Application]\nname=x\n[Context]\nshared=%s\nsockets=x11;wayland;%s\ndevices=%s\nfilesystems=%s\n[Session Bus Policy]\nfilesystems=host\n%s\n' "$2" "${5:-}" "$3" "$1" "${4:-}" >"$SCRATCH/metadata"
    nova-apps-facts flathub org.x.Y
  }
  stub flatpak '[[ $1 == remote-info ]] && cat "$SCRATCH/metadata"'
  [ "$(sandbox 'home;xdg-config/gtk-3.0;' 'network;ipc;' 'all;')" = '{"files":"all","network":true,"devices":true}' ]
  [ "$(sandbox 'xdg-run/pipewire-0;xdg-download:ro;' 'ipc;' 'dri;')" = '{"files":"some","network":false,"devices":false}' ]
  [ "$(sandbox 'xdg-run/pipewire-0;' '' '')" = '{"files":"none","network":false,"devices":false}' ]
  files() { sandbox "$1" '' '' "${2:-}" "${3:-}" | jq -r .files; }
  # Folders that are not the user's, and ones that are.
  [ "$(files '/var/lib/flatpak/app:ro;/tmp;xdg-config/gtk-3.0:ro;')" = none ]
  [ "$(files '/run/media;')" = some ]
  [ "$(files 'xdg-config;')" = some ]
  # No files of its own, and yet all: it has others read them.
  [ "$(files '' org.freedesktop.Flatpak=talk)" = all ]
  [ "$(files '' '' 'session-bus;')" = all ]
  [ "$(files '' org.freedesktop.Notifications=talk)" = none ]
  # Installed, as it was changed there.
  stub flatpak '[[ "$1 $2" == "info --show-permissions" ]] && printf "[Context]\nfilesystems=home;\n"'
  [ "$(nova-apps-facts flathub org.x.Y | jq -r .files)" = all ]
  stub flatpak 'exit 1'
  run nova-apps-facts flathub org.x.Y
  [[ $status == 1 && -z $output ]]
}

@test "the AUR: the best liked first, and nothing but its own address asked" {
  stub curl 'printf "%s\n" "$@" >>"$CALLS"
    echo "{\"type\":\"search\",\"results\":[{\"Name\":\"a\",\"Version\":\"1\",\"Description\":null,\"NumVotes\":1,\"Popularity\":0.1,\"LastModified\":5,\"OutOfDate\":7,\"Maintainer\":null},{\"Name\":\"b\",\"Version\":\"2\",\"Description\":\"B\",\"NumVotes\":9,\"Popularity\":3,\"LastModified\":6,\"OutOfDate\":null,\"Maintainer\":\"m\"}]}"'
  run nova-apps-aur search some '&app'
  [ "$status" -eq 0 ]
  [ "$(jq -c '.[0]' <<<"$output")" = '{"package":"b","version":"2","summary":"B","votes":9,"updated":6,"outdated":false,"orphaned":false}' ]
  [ "$(jq -c '.[1] | [.outdated, .orphaned]' <<<"$output")" = '[true,true]' ]
  grep -qx 'arg=some &app' "$CALLS"
}

@test "the AUR: too few letters or too many packages are not the connection's fault" {
  stub curl '[[ -s $SCRATCH/answer ]] && cat "$SCRATCH/answer"'
  try() { # answer words
    printf '%s' "$1" >"$SCRATCH/answer"
    run nova-apps-aur search x
    [[ $status == 1 && $output == *"$2"* ]] || { echo "$output"; return 1; }
  }
  try '{"error":"Query arg too small.","resultcount":0,"results":[],"type":"error","version":5}' "two letters or more"
  try '{"error":"Too many package results.","resultcount":0,"results":[],"type":"error","version":5}' "more of the name"
  try '<html>Sign in</html>' "Try again in a while"
  try '' "Check the connection"
}

@test "the AUR: built by the user's own helper, in a terminal, and the App Center hears of it" {
  stub nova-launch-tui 'shift; "$@" </dev/null'
  stub paru 'echo "paru $*" >>"$CALLS"'
  export XDG_RUNTIME_DIR=$SCRATCH/run
  mkdir -p "$XDG_RUNTIME_DIR/nova/apps"
  # Never into a system that is behind its package lists.
  stub pacman 'printf "linux 7.2-1 -> 7.3-1 [ignored]\nglibc 2.41-1 -> 2.42-1\n"'
  run nova-apps-aur install google-chrome
  [[ $status == 1 && $output == *"update the system first"* ]]
  [ ! -s "$CALLS" ]
  stub pacman 'echo "linux 7.2-1 -> 7.3-1 [ignored]"'
  run nova-apps-aur install google-chrome
  grep -qx 'paru -S -- google-chrome' "$CALLS"
  [ "$(jq -r .state "$XDG_RUNTIME_DIR/nova/apps/jobs")" = done ]
  run nova-apps-aur install '--root=/'
  [ "$status" -eq 2 ]
}

@test "the AUR: yay shows the recipe too, without being asked" {
  ! command -v paru >/dev/null || skip "this computer has a paru, which comes first"
  stub nova-launch-tui 'shift; "$@" </dev/null'
  stub pacman ''
  stub yay 'echo "yay $*" >>"$CALLS"'
  export XDG_RUNTIME_DIR=$SCRATCH/run
  mkdir -p "$XDG_RUNTIME_DIR/nova/apps"
  run nova-apps-aur install google-chrome
  grep -qx 'yay --diffmenu --answerdiff All -S -- google-chrome' "$CALLS"
}

@test "open: Flatpak starts its own, a package by the entry it has" {
  stub nova-launch 'echo "$*" >>"$CALLS"'
  stub pacman 'printf "%s\n" /usr/bin/x /usr/share/applications/kde/no.desktop /usr/share/applications/real.desktop'
  export NOVA_APPLICATIONS=$SCRATCH/applications
  mkdir -p "$NOVA_APPLICATIONS"
  touch "$NOVA_APPLICATIONS/gimp.desktop"
  nova-apps-open flathub org.gimp.GIMP
  nova-apps-open repo gimp gimp.desktop
  nova-apps-open repo gimp other.desktop
  nova-apps-open repo gimp ../evil.desktop
  [ "$(cat "$CALLS")" = "-- flatpak run org.gimp.GIMP
-- gimp.desktop
-- real.desktop
-- real.desktop" ]
}

@test "store: a page, a link, a search" {
  stub nova-shell 'shift 3; echo "$*" >>"$CALLS"'
  nova-apps-store
  nova-apps-store appstream://org.gimp.GIMP
  nova-apps-store --search 'two' '"words"'
  nova-apps-store --updates
  [ "$(cat "$CALLS")" = '{}
{"app":"org.gimp.GIMP"}
{"search":"two \"words\""}
{"page":"updates"}' ]
  run nova-apps-store --nothing
  [ "$status" -eq 2 ]
}

@test "store: Flathub's Install button opens the app's page" {
  stub nova-shell 'shift 3; echo "$*" >>"$CALLS"'
  write_file "$HOME/Downloads/Gimp (1).flatpakref" $'[Flatpak Ref]\nTitle=GIMP\nName=org.gimp.GIMP\nBranch=stable'
  nova-apps-store flatpak+https://dl.flathub.org/repo/appstream/org.gimp.GIMP.flatpakref
  nova-apps-store "file://$HOME/Downloads/Gimp%20(1).flatpakref"
  nova-apps-store "$HOME/Downloads/Gimp (1).flatpakref"
  [ "$(uniq -c "$CALLS")" = '      3 {"app":"org.gimp.GIMP"}' ]
}

@test "shots: kept in the state by their address, until nobody looks for 30 days" {
  stub curl 'while (($#)); do [[ $1 == -o ]] && out=$2; shift; done; echo curl >>"$CALLS"; printf picture >"$out"'
  local url=https://dl.flathub.org/media/a.png shots=$HOME/.local/state/nova/apps/shots hash
  hash=$(printf '%s' "$url" | sha256sum | cut -c1-32)
  run nova-apps-shots "$url" http://plain.example/b.png
  [ "$output" = "$url	$shots/$hash.png" ]
  touch -d '20 days ago' "$shots/$hash.png"
  touch -d '40 days ago' "$shots/old.png"
  run nova-apps-shots "$url"
  [ "$output" = "$url	$shots/$hash.png" ]
  [ "$(grep -c curl "$CALLS")" -eq 1 ]
  [ ! -e "$shots/old.png" ]
  [ "$(($(date +%s) - $(stat -c %Y "$shots/$hash.png")))" -lt 60 ]
}

@test "shots: a server's picture is one file, drawn with a gigabyte at most, and no work is left behind" {
  stub curl 'echo "$*" >>"$CALLS"; while (($#)); do [[ $1 == -o ]] && out=$2; shift; done; printf picture >"$out"'
  stub sandboxed 'ulimit -v >>"$CALLS"; printf png >"$2/made.png"'
  export NOVA_SANDBOXED=$SCRATCH/bin/sandboxed
  local url='https://maker.example/[1-999999].png' shots=$HOME/.local/state/nova/apps/shots
  mkdir -p "$shots/old.making.x"
  touch -d '40 days ago' "$shots/old.making.x"
  run nova-apps-shots "$url"
  [ "$(cat "${output#*$'\t'}")" = png ]
  grep -q -- '--globoff' "$CALLS"
  grep -qx 1048576 "$CALLS"
  [ "$(find "$shots" -mindepth 1 | wc -l)" -eq 1 ]
}

@test "autoupdate: off until it is switched on, and then a setting the timer looks for" {
  stub systemctl 'echo "$*" >>"$CALLS"'
  [ "$(nova-apps-autoupdate)" = off ]
  nova-apps-autoupdate on
  [ "$(nova-apps-autoupdate)" = on ]
  [ -e "$HOME/.config/nova/apps-autoupdate" ]
  grep -qx ConditionPathExists=%E/nova/apps-autoupdate "$REPO_ROOT/data/systemd/user/nova-apps-autoupdate.timer"
  nova-apps-autoupdate off
  [ "$(nova-apps-autoupdate)" = off ]
  [ "$(cat "$CALLS")" = "--user start nova-apps-autoupdate.timer
--user stop nova-apps-autoupdate.timer" ]
}

@test "autoupdate: once a day, never on a metered connection, and tried again after a failure" {
  stub systemctl ''
  stub busctl 'cat "$SCRATCH/metered" 2>/dev/null'
  stub flatpak 'case $1 in list) [[ $2 == --system ]] && echo x ;; update) echo "$*" >>"$CALLS"; [[ ! -e $SCRATCH/broken ]] ;; esac'
  nova-apps-autoupdate --run
  [ ! -s "$CALLS" ]
  nova-apps-autoupdate on
  echo 'u 3' >"$SCRATCH/metered"
  nova-apps-autoupdate --run
  [ ! -s "$CALLS" ]
  echo 'u 4' >"$SCRATCH/metered"
  touch "$SCRATCH/broken"
  nova-apps-autoupdate --run
  rm "$SCRATCH/broken"
  nova-apps-autoupdate --run
  nova-apps-autoupdate --run
  [ "$(cat "$CALLS")" = "update --system -y --noninteractive
update --system -y --noninteractive" ]
}
