#!/usr/bin/env bats

# nova-apps-apply, the App Center's root half, with a pacman of the test's
# own: what it runs, and what it refuses.

load ../test_helper

APPLY=$REPO_ROOT/src/apps/bin/nova-apps-apply

setup() {
  setup_scratch
  export CALLS=$SCRATCH/calls NOVA_PACMAN_DB=$SCRATCH/db NOVA_PACMAN_CACHE=$SCRATCH/cache
  export NOVA_WRITTEN_OUT=$REPO_ROOT/src/cli/bin/nova-written-out
  mkdir -p "$SCRATCH/bin" "$SCRATCH/db/sync" "$SCRATCH/cache"
  touch "$SCRATCH/db/sync/extra.db" "$CALLS"
  # What is installed, and what the repositories have: a name a line.
  printf '%s\n' firefox vulkan-radeon mesa libfoo helper >"$SCRATCH/have"
  printf '%s\n' gimp gimp-help steam lib32-vulkan-radeon flatpak archlinux-appstream-data >"$SCRATCH/repos"
  cat >"$SCRATCH/bin/pacman" <<'EOF'
#!/bin/bash
echo "pacman $*" >>"$CALLS"
last=${*: -1}
case " $* " in
  *" -Si "*) grep -qx -- "$last" "$SCRATCH/repos" ;;
  *" -Qu "*) cat "$SCRATCH/behind" 2>/dev/null ;;
  *" -Q "*) grep -qx -- "$last" "$SCRATCH/have" ;;
  *" -Qqs "*) echo vulkan-radeon ;;
  *" -T "*) echo lib32-vulkan-driver; exit 127 ;;
  *" -Sp "*"%n"*) [[ $* != *steam* ]] || echo lib32-nvidia-utils; echo "$last" ;;
  *" -Sp "*"%s"*) echo 100000 ;;
  *" -Qlq "*) [[ $last == libfoo ]] || echo "/usr/share/applications/$last.desktop" ;;
  *" -Rsp "*)
    [[ ! -e $SCRATCH/needed ]] || { cat "$SCRATCH/needed"; exit 1; }
    echo "$last"; cat "$SCRATCH/along" 2>/dev/null; true ;;
  *" -Qqdt "*) cat "$SCRATCH/orphans" 2>/dev/null ;;
  *" -S "*)
    mkdir "$NOVA_PACMAN_CACHE/download-x"
    head -c 40000 /dev/zero >"$NOVA_PACMAN_CACHE/download-x/a"
    sleep "$(cat "$SCRATCH/slow" 2>/dev/null || echo 0)" ;;
esac
EOF
  # Both run the rest of their words.
  printf '#!/bin/bash\nwhile [[ $1 != -- ]]; do shift; done; shift; exec "$@"\n' >"$SCRATCH/bin/systemd-run"
  cp "$SCRATCH/bin/systemd-run" "$SCRATCH/bin/systemd-inhibit"
  printf '#!/bin/bash\necho "flatpak $*" >>"$CALLS"\numask >"$SCRATCH/umask"\n' >"$SCRATCH/bin/flatpak"
  printf '#!/bin/bash\necho "sync $*" >>"$SCRATCH/synced"\n' >"$SCRATCH/bin/sync"
  # /boot is a FAT, as on a computer that starts by UEFI.
  printf '#!/bin/bash\n[[ $* == "-f -c %%T /boot" ]] && echo msdos || echo btrfs\n' >"$SCRATCH/bin/stat"
  chmod +x "$SCRATCH"/bin/*
  export PATH=$SCRATCH/bin:$PATH
}

teardown() { teardown_scratch; }

@test "install: the package, the extras there are as dependencies, and nothing upgraded" {
  run "$APPLY" install gimp gimp-help gimp-gone
  [ "$status" -eq 0 ]
  grep -qx 'pacman --noconfirm -S --needed -- gimp gimp-help' "$CALLS"
  grep -qx 'pacman -D --asexplicit -- gimp' "$CALLS"
  grep -qx 'pacman -D --asdeps -- gimp-help' "$CALLS"
  fails grep -qE -- '-S(y|u)' "$CALLS"
}

@test "install: printing is turned on with it, for the one password, and nothing else is" {
  printf '#!/bin/bash\necho "systemctl $*" >>"$CALLS"\n' >"$SCRATCH/bin/systemctl"
  chmod +x "$SCRATCH/bin/systemctl"
  printf '%s\n' cups ipp-usb >>"$SCRATCH/repos"
  run "$APPLY" install gimp
  [ "$status" -eq 0 ]
  fails grep -q '^systemctl ' "$CALLS"
  rm -r "$NOVA_PACMAN_CACHE/download-x"
  run "$APPLY" install cups ipp-usb
  [ "$status" -eq 0 ]
  [ "$(tail -n 1 "$CALLS")" = 'systemctl --quiet enable --now cups.socket' ]
}

@test "a package that was cut off while it was unpacked: the system's update first, which mends it" {
  mkdir -p "$SCRATCH/db/local/gimp-3.0-1"
  run "$APPLY" install gimp
  [ "$status" -eq 3 ]
  touch "$SCRATCH/db/local/gimp-3.0-1/desc"
  run "$APPLY" install gimp
  [ "$status" -eq 3 ]
  [ ! -s "$CALLS" ]
  echo x >"$SCRATCH/db/local/gimp-3.0-1/desc"
  run "$APPLY" install gimp
  [ "$status" -eq 0 ]
}

@test "the boot menu is on the disk while pacman works, and all of it before the app is there" {
  echo 1 >"$SCRATCH/slow"
  run "$APPLY" install gimp
  [ "$status" -eq 0 ]
  [ "$(head -n 2 "$SCRATCH/synced")" = $'sync -f /boot\nsync /boot' ]
  [ "$(tail -n 3 "$SCRATCH/synced")" = $'sync -f / /var\nsync -f /boot\nsync /boot' ]
  rm "$SCRATCH/synced"
  run "$APPLY" remove firefox
  [ "$status" -eq 0 ]
  [ "$(tail -n 3 "$SCRATCH/synced")" = $'sync -f / /var\nsync -f /boot\nsync /boot' ]
}

@test "install: how much has arrived, and not what an old download left" {
  echo 1.3 >"$SCRATCH/slow"
  mkdir "$SCRATCH/cache/download-old"
  head -c 90000 /dev/zero >"$SCRATCH/cache/download-old/a"
  run "$APPLY" install gimp
  [ "$status" -eq 0 ]
  # The folder itself has a size too.
  [[ $(grep '^@' <<<"$output") == @4[0-9] ]]
}

@test "install: cancelled, nothing is left behind once pacman is through" {
  echo 2 >"$SCRATCH/slow"
  setsid "$APPLY" install gimp >"$SCRATCH/said" 2>&1 3>&- &
  for _ in {1..50}; do [[ ! -s $SCRATCH/said ]] || break; sleep 0.1; done
  kill "$!"
  for _ in {1..60}; do pgrep -s "$!" >/dev/null || break; sleep 0.1; done
  fails pgrep -s "$!" -a
}

@test "install: a game's 32-bit graphics driver is this computer's, not the first by name" {
  run "$APPLY" install steam
  [ "$status" -eq 0 ]
  grep -qx 'pacman --noconfirm -S --needed -- steam lib32-vulkan-radeon' "$CALLS"
}

@test "install: never into a system that is behind its package lists, or has none" {
  printf 'linux 7.2-1 -> 7.3-1 [ignored]\nglibc 2.41-1 -> 2.42-1\n' >"$SCRATCH/behind"
  run "$APPLY" install gimp
  [ "$status" -eq 3 ]
  printf 'linux 7.2-1 -> 7.3-1 [ignored]\n' >"$SCRATCH/behind"
  run "$APPLY" install gimp
  [ "$status" -eq 0 ]
  rm "$SCRATCH/db/sync/extra.db"
  run "$APPLY" install gimp
  [ "$status" -eq 3 ]
}

@test "install: only a name the repositories have" {
  run "$APPLY" install nowhere
  [ "$status" -eq 1 ]
  [[ $output == *"nowhere is not in this computer's repositories"* ]]
  for name in --overwrite=* ./x.pkg.tar.zst https://x/y extra/gimp 'a b'; do
    run "$APPLY" install "$name"
    [ "$status" -eq 2 ]
    run "$APPLY" install gimp "$name"
    [ "$status" -eq 2 ]
  done
  fails grep -q -- ' -S ' "$CALLS"
}

@test "nothing while something else has pacman's lock" {
  exec 8>"$SCRATCH/db/db.lck"
  run "$APPLY" install gimp
  exec 8>&-
  [ "$status" -eq 75 ]
  [ ! -s "$CALLS" ]
}

@test "a lock that a power cut left holds nothing up" {
  touch "$SCRATCH/db/db.lck"
  run "$APPLY" install gimp
  [ "$status" -eq 0 ]
  [ ! -e "$SCRATCH/db/db.lck" ]
}

@test "remove: an app with what it alone needed, then its extras nothing needs" {
  echo helper >"$SCRATCH/orphans"
  run "$APPLY" remove firefox helper
  [ "$status" -eq 0 ]
  grep -qx 'pacman --noconfirm -Rns -- firefox' "$CALLS"
  grep -qx 'pacman --noconfirm -Rns -- helper' "$CALLS"
}

@test "remove: what the system stands on stays, though the app alone needed it" {
  printf 'libfoo\nnetworkmanager\n' >"$SCRATCH/along"
  echo helper >"$SCRATCH/orphans"
  run "$APPLY" remove firefox helper
  [ "$status" -eq 0 ]
  grep -qx 'pacman --noconfirm -Rn -- firefox' "$CALLS"
  grep -qx 'pacman --noconfirm -Rn -- helper' "$CALLS"
  fails grep -q -- '-Rns' "$CALLS"
}

@test "remove: apps for the system's things are apps" {
  printf '%s\n' systemdgenie pacman-offline vulkan-tools >>"$SCRATCH/have"
  for name in systemdgenie pacman-offline vulkan-tools; do
    run "$APPLY" remove "$name"
    [ "$status" -eq 0 ]
  done
}

@test "remove: never the system's, Nova's, a library, or what another app needs" {
  printf '%s\n' nova nova-keyring linux-cachyos hyprland >>"$SCRATCH/have"
  for name in nova nova-keyring linux-cachyos mesa hyprland; do
    run "$APPLY" remove "$name"
    [ "$status" -eq 1 ]
    [[ $output == *"$name is part of the system"* ]]
  done
  run "$APPLY" remove libfoo
  [[ $status == 1 && $output == *"libfoo is not an app"* ]]
  run "$APPLY" remove gimp
  [[ $status == 1 && $output == *"gimp is not installed"* ]]
  echo ":: removing firefox breaks dependency 'firefox' required by kiosk" >"$SCRATCH/needed"
  run "$APPLY" remove firefox
  [[ $status == 1 && $output == *"kiosk needs it"* ]]
  fails grep -qE -- ' -Rns? ' "$CALLS"
}

@test "setup: what is missing of Flatpak and the list of apps, and Flathub" {
  umask 0
  run "$APPLY" setup
  umask 022
  [ "$status" -eq 0 ]
  # What root writes here is not for all to change.
  [ "$(cat "$SCRATCH/umask")" = 0022 ]
  grep -qx 'pacman --noconfirm -S --needed -- flatpak archlinux-appstream-data' "$CALLS"
  grep -q '^flatpak remote-add --system --if-not-exists flathub ' "$CALLS"
  echo flatpak >>"$SCRATCH/have"
  : >"$CALLS"
  rm -r "$NOVA_PACMAN_CACHE/download-x"
  run "$APPLY" setup
  grep -qx 'pacman --noconfirm -S --needed -- archlinux-appstream-data' "$CALLS"
  run "$APPLY" setup gimp
  [ "$status" -eq 2 ]
}
