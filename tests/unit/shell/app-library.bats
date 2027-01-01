#!/usr/bin/env bats

# nova-app-library (src/shell/app-library) as the menu runs it, on a home and
# system folders of the test's own. What it leaves out, and how, is in its own
# tests; this is that the whole of it holds: one answer, in JSON, whatever a
# stranger's files are.

load ../test_helper

setup_file() {
  if command -v cargo >/dev/null; then
    (cd "$REPO_ROOT" && cargo build --quiet --package nova-app-library)
  else
    # Without cargo, one left in target/ would be of other code.
    export NOVA_APP_LIBRARY_UNBUILT=1
  fi
}

setup() {
  [[ -z ${NOVA_APP_LIBRARY_UNBUILT:-} ]] || needs "cargo, to build nova-app-library"
  setup_scratch
  export HOME=$SCRATCH/home XDG_DATA_DIRS=$SCRATCH/flatpak:$SCRATCH/system NOVA_PATH=$SCRATCH/nova LANG=C.UTF-8
  unset XDG_DATA_HOME
  apps=$HOME/.local/share/applications
  mkdir -p "$apps" "$SCRATCH"/{system,flatpak}/applications "$SCRATCH/app" "$NOVA_PATH/default"
  cp "$REPO_ROOT/data/defaults/launcher.hides" "$NOVA_PATH/default/"
  SCAN=${CARGO_TARGET_DIR:-$REPO_ROOT/target}/debug/nova-app-library
}

teardown() { teardown_scratch; }

entry() { # folder id lines...
  local file=$1/applications/$2.desktop
  printf '[Desktop Entry]\nType=Application\nName=%s\nExec=true %s\n' "$2" "$2" >"$file"
  shift 2
  ((!$#)) || printf '%s\n' "$@" >>"$file"
}

scan() { timeout 10 "$SCAN" Nova:Hyprland; }
ids() { jq -r '.apps[].id' | sort | paste -sd ' '; }

@test "on a computer with Plasma, its settings modules and helpers stay out, and its apps are in" {
  local module
  entry "$SCRATCH/system" org.kde.dolphin 'GenericName=File Manager'
  entry "$SCRATCH/system" org.kde.kate
  # As plasma-workspace, kde-cli-tools and kdeconnect install them.
  for module in kcm_kscreen kcm_mouse; do entry "$SCRATCH/system" "$module" "Exec=systemsettings $module" 'OnlyShowIn=KDE;'; done
  entry "$SCRATCH/system" kcm_fonts "Exec=kcmshell6 kcm_fonts" NoDisplay=true
  entry "$SCRATCH/system" kdesystemsettings
  entry "$SCRATCH/system" org.kde.plasmashell NoDisplay=true
  entry "$SCRATCH/system" org.kde.spectacle
  entry "$SCRATCH/system" org.kde.spectacle.old X-KDE-AliasFor=org.kde.spectacle
  [ "$(scan | ids)" = "org.kde.dolphin org.kde.kate" ]
}

@test "there is one updater in the menu, Nova's" {
  entry "$SCRATCH/system" arch-update Name=Cachy-Update Terminal=true
  entry "$SCRATCH/system" cachyos-pi
  [ "$(scan | ids)" = cachyos-pi ]
}

@test "the user's own copy of an entry wins, and brings back one Nova leaves out" {
  entry "$SCRATCH/system" editor
  entry "$HOME/.local/share" editor NoDisplay=true
  entry "$SCRATCH/system" cups
  [ "$(scan | ids)" = "" ]
  entry "$HOME/.local/share" cups
  [ "$(scan | ids)" = "cups" ]
}

@test "a Flatpak, linked into its folder, is an app with its icon; a broken link is none" {
  local icons=$SCRATCH/flatpak/icons/hicolor/scalable/apps
  mkdir -p "$icons"
  printf '[Desktop Entry]\nName=Game\nExec=true\nIcon=org.game.Game\nPrefersNonDefaultGPU=true\n' >"$SCRATCH/app/org.game.Game.desktop"
  echo '<svg/>' >"$SCRATCH/app/icon.svg"
  ln -s "$SCRATCH/app/org.game.Game.desktop" "$SCRATCH/flatpak/applications/"
  ln -s "$SCRATCH/app/icon.svg" "$icons/org.game.Game.svg"
  ln -s "$SCRATCH/app/gone.desktop" "$SCRATCH/flatpak/applications/gone.desktop"
  run scan
  [ "$(ids <<<"$output")" = org.game.Game ]
  [ "$(jq -r '.icons["org.game.Game"]' <<<"$output")" = "$icons/org.game.Game.svg" ]
  [ "$(jq -c .discrete <<<"$output")" = '["org.game.Game"]' ]
}

@test "untrusted: no link is followed out of a folder, and a FIFO, a loop or a huge entry holds nothing up" {
  mkdir -p "$SCRATCH/outside"
  entry "$SCRATCH/system" plain
  cp "$SCRATCH/system/applications/plain.desktop" "$SCRATCH/outside/out.desktop"
  ln -s "$SCRATCH/outside" "$apps/outside"
  ln -s / "$apps/root"
  ln -s . "$apps/loop"
  mkfifo "$apps/fifo.desktop" "$SCRATCH/fifo"
  ln -s "$SCRATCH/fifo" "$apps/to-fifo.desktop"
  ln -s /dev/zero "$apps/zero.desktop"
  truncate -s 2G "$apps/huge.desktop"
  [ "$(scan | ids)" = plain ]
}

@test "untrusted: a name's newlines, quotes and escapes are only its text, in one line of JSON and in the menu" {
  local odd=$'new\nline "quoted" \\ \e[31m\t'
  printf '[Desktop Entry]\nName=Odd "one" \\\\ \e[31m\nExec=true\n' >"$apps/$odd.desktop"
  run scan
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  [ "$(jq -r '.apps[0].id' <<<"$output")" = "$odd" ]
  [ "$(jq -r '.apps[0].name' <<<"$output")" = 'Odd "one" \ [31m' ]
  [ "$(jq -r '.apps[0].run[-1]' <<<"$output")" = "$odd.desktop" ]
}

@test "files: each search on stdin has its answer, and the program ends with stdin" {
  mkdir -p "$HOME/Documents" "$HOME/.cache"
  touch "$HOME/Documents/Tax return.pdf" "$HOME/.cache/tax"
  run timeout 10 "$SCAN" files < <(printf 'tax\n'; sleep 1; printf 'nothing like it\n'; sleep 1)
  [ "$status" -eq 0 ]
  [ "$(jq -rs 'map(select(.query == "tax")) | last | .files[].path' <<<"$output")" = "$HOME/Documents/Tax return.pdf" ]
  [ "$(jq -rs 'map(select(.query == "nothing like it")) | last | .files | length' <<<"$output")" -eq 0 ]
}
