#!/usr/bin/env bats
load ../test_helper

setup() {
  setup_scratch
  export HOME="$SCRATCH/home" XDG_DATA_HOME="$SCRATCH/user" XDG_DATA_DIRS="$SCRATCH/system"
  export PATH="$SCRATCH/bin:$PATH" CALLS="$SCRATCH/calls" OWNER=editor
  mkdir -p "$SCRATCH/bin" "$XDG_DATA_DIRS/applications" "$XDG_DATA_HOME/applications"
  write_file "$XDG_DATA_DIRS/applications/editor.desktop" '[Desktop Entry]'
  stub pacman 'case $1 in
    -Qqo) [[ -n $OWNER ]] || exit 1; echo "$OWNER" ;;
    -R*)
      # As pacman: -n and --print are not taken together.
      if [[ $1 == -Rns && " $* " == *" --print "* ]]; then
        echo "error: invalid option: '"'"'--nosave'"'"' and '"'"'--print'"'"' may not be used together" >&2; exit 1
      fi
      if [[ -n ${DEPENDENCY_ERROR:-} ]]; then echo "$DEPENDENCY_ERROR" >&2; exit 1; fi ;;
  esac'
  stub nova-as-root 'if [[ -n ${REMOVE_ERROR:-} ]]; then echo "$REMOVE_ERROR" >&2; exit "${REMOVE_CODE:-1}"; fi'
  stub nova-notification-send ':'
  stub update-desktop-database ':'
  stub flatpak 'case $1 in
    info) [[ $2 == "${FLATPAK_SCOPE:-}" ]] ;;
    uninstall) if [[ -n ${REMOVE_ERROR:-} ]]; then echo "$REMOVE_ERROR" >&2; exit 1; fi ;;
  esac'
  remove="$REPO_ROOT/src/cli/bin/nova-remove-launcher-entry"
}
teardown() { teardown_scratch; }
stub() {
  printf '#!/bin/bash\nprintf "%%s\\n" "%s $*" >>"$CALLS"\n%s\n' "$1" "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

@test "launcher removal checks dependencies before one polkit removal and reports success" {
  run "$remove" editor 'Text Editor'
  [ "$status" -eq 0 ]
  [[ $(cat "$CALLS") == *'pacman -Rs --print --print-format %n -- editor'*'nova-as-root pacman -Rns --noconfirm -- editor'*'nova-notification-send Removed Text Editor'* ]]
  [ "$(grep -c '^nova-as-root ' "$CALLS")" -eq 1 ]
}

@test "Nova and its required packages cannot be removed" {
  OWNER=nova run "$remove" editor
  [ "$status" -eq 1 ]
  [[ $(cat "$CALLS") == *'part of Nova'* ]]
  fails grep -qE '^nova-as-root ' "$CALLS"
  OWNER=nova-keyring run "$remove" editor
  [ "$status" -eq 1 ]
  DEPENDENCY_ERROR="error: removing editor breaks dependency 'editor' required by nova" run "$remove" editor
  [ "$status" -eq 1 ]
  [[ $(cat "$CALLS") == *'Needed by nova.'* ]]
  fails grep -qE '^nova-as-root ' "$CALLS"
}

@test "another app needing a package refuses removal and explains why" {
  DEPENDENCY_ERROR=$'error: failed to prepare transaction (could not satisfy dependencies)\n:: removing editor breaks dependency \'editor<3\' required by another-app\n:: removing editor breaks dependency \'editor\' required by a-third' run "$remove" editor
  [ "$status" -eq 1 ]
  [[ $(cat "$CALLS") == *'Could not remove editor Needed by a-third, another-app. Remove that first.'* ]]
  fails grep -qE '^nova-as-root ' "$CALLS"
}

@test "what pacman stopped at is reported, and a password not accepted; closing its question is not" {
  REMOVE_ERROR='error: <failed>' run "$remove" editor 'My Editor'
  [ "$status" -eq 1 ]
  [[ $(cat "$CALLS") == *'Could not remove My Editor error: &lt;failed>'* ]]
  REMOVE_ERROR='Error executing command as another user: Not authorized' REMOVE_CODE=127 run "$remove" editor 'My Editor'
  [ "$status" -eq 1 ]
  [[ $(cat "$CALLS") == *'Could not remove My Editor The password was not accepted. Try again.'* ]]
  rm "$CALLS"
  REMOVE_ERROR='Error executing command as another user: Request dismissed' REMOVE_CODE=126 run "$remove" editor 'My Editor'
  [ "$status" -eq 1 ]
  fails grep -q '^nova-notification-send ' "$CALLS"
}

@test "user and system flatpaks use their own scope without nova-as-root" {
  OWNER='' FLATPAK_SCOPE=--user run "$remove" editor
  [ "$status" -eq 0 ]
  [[ $(cat "$CALLS") == *'flatpak uninstall --user -y -- editor'* ]]
  fails grep -qE '^nova-as-root ' "$CALLS"
  OWNER='' FLATPAK_SCOPE=--system run "$remove" editor
  [ "$status" -eq 0 ]
  [[ $(cat "$CALLS") == *'flatpak uninstall --system -y -- editor'* ]]
}

@test "a user launcher is deleted and unknown system launchers stay put" {
  write_file "$XDG_DATA_HOME/applications/editor.desktop" '[Desktop Entry]'
  run "$remove" editor
  [ "$status" -eq 0 ]
  [ ! -e "$XDG_DATA_HOME/applications/editor.desktop" ]
  fails grep -qE '^nova-as-root |^pacman |^flatpak ' "$CALLS"
  OWNER='' run "$remove" editor
  [ "$status" -eq 1 ]
  [ -f "$XDG_DATA_DIRS/applications/editor.desktop" ]
  [[ $(cat "$CALLS") == *'It did not come from a repository'* ]]
}

@test "an AppImage that was kept goes to the trash with its entry and icon" {
  stub gio 'rm "$3"'
  local image="$HOME/Applications/Sketch Book.AppImage" id=appimage-Sketch-Book
  write_file "$image" ''
  write_file "$XDG_DATA_HOME/icons/$id.svg" ''
  write_file "$XDG_DATA_HOME/applications/$id.desktop" $'[Desktop Entry]\nX-Nova-AppImage='"$image"
  run "$remove" "$id" Sketchbook
  [ "$status" -eq 0 ]
  [ ! -e "$image" ]
  [ ! -e "$XDG_DATA_HOME/icons/$id.svg" ]
  [ ! -e "$XDG_DATA_HOME/applications/$id.desktop" ]
  [[ $(cat "$CALLS") == *'gio trash -- '*'nova-notification-send Removed Sketchbook'* ]]
}

@test "an entry in a folder, as Wine's are, is removed" {
  local entry="$XDG_DATA_HOME/applications/wine/Programs/My-App/My App.desktop"
  write_file "$entry" '[Desktop Entry]'
  run "$remove" 'wine-Programs-My-App-My App'
  [ "$status" -eq 0 ]
  [ ! -e "$entry" ]
  write_file "$SCRATCH/out/x.desktop" '[Desktop Entry]'
  run "$remove" '..-..-out-x'
  [ "$status" -eq 1 ]
  [ -e "$SCRATCH/out/x.desktop" ]
}

# The session's copy, with an option for the app's sign-ins (nova-launch).
@test "the copy a session has of an entry is not taken for the app's own" {
  write_file "$SCRATCH/run/nova/sign-ins/share/applications/editor.desktop" '[Desktop Entry]'
  XDG_DATA_DIRS=$SCRATCH/run/nova/sign-ins/share:$XDG_DATA_DIRS run "$remove" editor
  [ "$status" -eq 0 ]
  grep -qxF "pacman -Qqo -- $SCRATCH/system/applications/editor.desktop" "$CALLS"
}

@test "launcher IDs cannot traverse directories and names stay literal" {
  run "$remove" ../editor
  [ "$status" -eq 2 ]
  [ ! -e "$CALLS" ]
  run "$remove" editor 'Editor; $(touch unsafe)'
  [ "$status" -eq 0 ]
  [[ $(cat "$CALLS") == *'Removed Editor; $(touch unsafe)'* ]]
  [ ! -e unsafe ]
}
