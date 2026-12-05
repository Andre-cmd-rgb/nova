#!/usr/bin/env bats

# Where every program of the session keeps the shaders Mesa and NVIDIA's
# driver compile for it: data/session/uwsm/10-nova points both at the folder
# data/session/bin/nova-session-shader-cache makes,
# ~/.local/state/nova/shader-cache, never ~/.cache, where any app can write
# and what is there would run in Hyprland. A folder refused turns every
# program's cache off; Flatpak apps keep their own.

load ../test_helper

setup() {
  setup_scratch
  export HOME=$SCRATCH/home
  mkdir -p "$HOME" "$SCRATCH/bin"
  HELPER=$REPO_ROOT/data/session/bin/nova-session-shader-cache
  FOLDER=$HOME/.local/state/nova/shader-cache
  # 10-nova with the tree's helpers for the installed ones.
  sed -e "s|/usr/lib/nova/bin/nova-session-shader-cache|$HELPER|g" \
    -e "s|/usr/lib/nova/bin/nova-session-profile|$REPO_ROOT/data/session/bin/nova-session-profile|g" \
    "$REPO_ROOT/data/session/uwsm/10-nova" >"$SCRATCH/10-nova"
  # A flatpak that says what it was asked and writes the override as
  # flatpak does, a name at a time.
  cat >"$SCRATCH/bin/flatpak" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"$NOVA_TEST_CALLS"
global=$FLATPAK_USER_DIR/overrides/global
mkdir -p "${global%/*}"
names=$(sed -n 's/^unset-environment=//p' "$global" 2>/dev/null)
for arg in "$@"; do
  case $arg in --unset-env=*) names+="${arg#--unset-env=};" ;; esac
done
printf '[Context]\nunset-environment=%s\n' "$names" >"$global"
EOF
  chmod +x "$SCRATCH/bin/flatpak"
  export NOVA_FLATPAK=$SCRATCH/bin/flatpak FLATPAK_USER_DIR=$SCRATCH/flatpak NOVA_TEST_CALLS=$SCRATCH/calls
}

teardown() { teardown_scratch; }

# The session's env file, sourced by sh as uwsm has it (IFS=':'), with <name=value>s
# from the login: what it leaves of the caches' settings, a line.
session() { # name=value...
  env -i HOME="$HOME" PATH="$SCRATCH/bin:/usr/bin" SHELL=/bin/bash XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" \
    NOVA_FLATPAK="$NOVA_FLATPAK" FLATPAK_USER_DIR="$FLATPAK_USER_DIR" NOVA_TEST_CALLS="$NOVA_TEST_CALLS" "$@" \
    sh -c 'IFS=:; . "$1"; echo "dir=${MESA_SHADER_CACHE_DIR-unset} nv=${__GL_SHADER_DISK_CACHE_PATH-unset} off=${MESA_SHADER_CACHE_DISABLE-unset} nvon=${__GL_SHADER_DISK_CACHE-unset}"' _ "$SCRATCH/10-nova"
}

mode() { stat -c %a -- "$1"; }

@test "the session points Mesa's and NVIDIA's shaders at ~/.local/state/nova/shader-cache, the user's alone, whatever came before" {
  run session MESA_SHADER_CACHE_DIR="$HOME/.cache/planted" __GL_SHADER_DISK_CACHE_PATH="$HOME/.cache/nvidia"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ $output == *"dir=$FOLDER nv=$FOLDER off=unset nvon=unset" ]]
  [ "$(mode "$FOLDER")" = 700 ]
  [ ! -e "$HOME/.cache" ]
  # XDG_STATE_HOME counts where it is a whole path in the home.
  run session XDG_STATE_HOME="$HOME/state/"
  [[ $output == *"dir=$HOME/state/nova/shader-cache nv=$HOME/state/nova/shader-cache "* ]]
  # A folder already there that others can read is made the user's alone.
  chmod 755 "$FOLDER"
  run session
  [[ $output == *"dir=$FOLDER "* ]]
  [ "$(mode "$FOLDER")" = 700 ]
}

@test "a link on the way, a file, a folder others write to or one out of the home turns every program's shader cache off" {
  mkdir -p "$HOME/.local/state" "$SCRATCH/elsewhere"
  ln -s "$SCRATCH/elsewhere" "$HOME/.local/state/nova"
  run session MESA_SHADER_CACHE_DIR="$HOME/.cache/planted"
  echo "$output"
  [[ $output == *"nova-session-shader-cache: $HOME/.local/state/nova is a link: no program of the session keeps compiled shaders"* ]]
  [[ $output == *"dir=unset nv=unset off=true nvon=0" ]]
  [ -z "$(ls -A "$SCRATCH/elsewhere")" ]
  # The folder itself a link.
  rm "$HOME/.local/state/nova"
  mkdir "$HOME/.local/state/nova"
  ln -s "$SCRATCH/elsewhere" "$FOLDER"
  run "$HELPER"
  [ "$status" -eq 1 ]
  [[ $output == *"$FOLDER is a link"* ]]
  [ -z "$(ls -A "$SCRATCH/elsewhere")" ]
  rm "$FOLDER"
  touch "$FOLDER"
  run "$HELPER"
  [ "$status" -eq 1 ]
  [[ $output == *"$FOLDER is not a folder"* ]]
  rm "$FOLDER"
  chmod 757 "$HOME/.local/state"
  run "$HELPER"
  [ "$status" -eq 1 ]
  [[ $output == *"$HOME/.local/state can be written by others"* ]]
  chmod 755 "$HOME/.local/state"
  run env XDG_STATE_HOME="$SCRATCH/state" "$HELPER"
  [ "$status" -eq 1 ]
  [[ $output == *"$SCRATCH/state/nova/shader-cache is not in the home"* ]]
  [ ! -e "$SCRATCH/state" ]
  run env XDG_STATE_HOME="$HOME/../out" "$HELPER"
  [ "$status" -eq 1 ]
  [[ $output == *"goes up or around"* ]]
  [ ! -e "$SCRATCH/out" ]
  run env HOME=home "$HELPER"
  [ "$status" -eq 1 ]
  [[ $output == *"HOME is not a whole path"* ]]
  # And with each put right, the folder.
  run "$HELPER"
  [ "$status" -eq 0 ]
  [ "$output" = "$FOLDER" ]
}

@test "--check makes, changes and prints nothing, and says only why the folder is refused (nova doctor asks so)" {
  run "$HELPER" --check
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$HOME/.local" ]
  # A folder others can read would be made the user's alone: not here.
  mkdir -p "$FOLDER"
  chmod 755 "$FOLDER"
  run "$HELPER" --check
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(mode "$FOLDER")" = 755 ]
  rmdir "$FOLDER"
  ln -s "$SCRATCH" "$FOLDER"
  run "$HELPER" --check
  [ "$status" -eq 1 ]
  [ "$output" = "$FOLDER is a link" ]
  [ ! -e "$SCRATCH/calls" ]
  run "$HELPER" --checks
  [ "$status" -eq 2 ]
  [[ $output == "Usage: nova-session-shader-cache [--check]" ]]
}

@test "Flatpak apps keep their own shader caches: the user's override takes the session's settings out of their environment, once" {
  run "$HELPER"
  [ "$status" -eq 0 ]
  [ "$output" = "$FOLDER" ]
  [ "$(cat "$SCRATCH/calls")" = "override --user --unset-env=MESA_SHADER_CACHE_DIR --unset-env=MESA_SHADER_CACHE_DISABLE --unset-env=__GL_SHADER_DISK_CACHE_PATH --unset-env=__GL_SHADER_DISK_CACHE" ]
  run "$HELPER"
  [ "$(wc -l <"$SCRATCH/calls")" -eq 1 ]
  # An override that has some asks for the rest alone.
  printf '[Context]\nunset-environment=FOO;MESA_SHADER_CACHE_DIR;__GL_SHADER_DISK_CACHE;\n' >"$FLATPAK_USER_DIR/overrides/global"
  : >"$SCRATCH/calls"
  run "$HELPER"
  [ "$(cat "$SCRATCH/calls")" = "override --user --unset-env=MESA_SHADER_CACHE_DISABLE --unset-env=__GL_SHADER_DISK_CACHE_PATH" ]
  # A value of the user's own for every app, even an empty one, is kept:
  # --unset-env would replace it. Names in another group are not values.
  printf '[Environment]\nMESA_SHADER_CACHE_DISABLE=true\n__GL_SHADER_DISK_CACHE_PATH =\n\n[Other]\nMESA_SHADER_CACHE_DIR=x\n' \
    >"$FLATPAK_USER_DIR/overrides/global"
  : >"$SCRATCH/calls"
  run "$HELPER"
  [ "$(cat "$SCRATCH/calls")" = "override --user --unset-env=MESA_SHADER_CACHE_DIR --unset-env=__GL_SHADER_DISK_CACHE" ]
  # A flatpak that fails, or none, changes nothing of the folder's answer.
  printf '#!/bin/sh\nexit 1\n' >"$SCRATCH/bin/flatpak"
  rm "$FLATPAK_USER_DIR/overrides/global"
  run "$HELPER"
  [ "$status" -eq 0 ]
  [[ $output == *"Flatpak apps could not be told to keep their own shader caches"* ]]
  [[ $output == *"$FOLDER" ]]
  run env NOVA_FLATPAK="$SCRATCH/no-flatpak" "$HELPER"
  [ "$status" -eq 0 ]
  [ "$output" = "$FOLDER" ]
}

@test "flatpak itself writes the override as the helper reads it" {
  local real
  real=$(PATH=/usr/bin:/bin command -v flatpak) || needs flatpak
  run env NOVA_FLATPAK="$real" "$HELPER"
  [ "$status" -eq 0 ]
  [ "$output" = "$FOLDER" ]
  # Its list, in an order of its own, has each name.
  line=";$(sed -n 's/^unset-environment=//p' "$FLATPAK_USER_DIR/overrides/global");"
  for name in MESA_SHADER_CACHE_DIR MESA_SHADER_CACHE_DISABLE __GL_SHADER_DISK_CACHE_PATH __GL_SHADER_DISK_CACHE; do
    [[ $line == *";$name;"* ]] || { echo "$name is not in $line"; false; }
  done
  # Read back, nothing is missing: the stub is not called.
  run "$HELPER"
  [ "$output" = "$FOLDER" ]
  [ ! -e "$SCRATCH/calls" ]
  # And flatpak's own word for what every app gets.
  run "$real" override --user --show
  [[ $output == *"unset-environment="*"__GL_SHADER_DISK_CACHE_PATH;"* ]]
}

@test "a value the user gave one of the settings for every Flatpak app, with flatpak itself, is kept" {
  local real
  real=$(PATH=/usr/bin:/bin command -v flatpak) || needs flatpak
  # The user's own, before the first login with the helper, and one set
  # after it: flatpak takes that name out of its unset-environment then.
  "$real" override --user --env=MESA_SHADER_CACHE_DISABLE=true
  run env NOVA_FLATPAK="$real" "$HELPER"
  [ "$status" -eq 0 ]
  "$real" override --user --env=__GL_SHADER_DISK_CACHE_PATH=/opt/shaders
  run env NOVA_FLATPAK="$real" "$HELPER"
  [ "$output" = "$FOLDER" ]
  run "$real" override --user --show
  echo "$output"
  [[ $'\n'$output$'\n' == *$'\nMESA_SHADER_CACHE_DISABLE=true\n'* ]]
  [[ $'\n'$output$'\n' == *$'\n__GL_SHADER_DISK_CACHE_PATH=/opt/shaders\n'* ]]
  line=";$(sed -n 's/^unset-environment=//p' <<<"$output");"
  for name in MESA_SHADER_CACHE_DIR __GL_SHADER_DISK_CACHE; do
    [[ $line == *";$name;"* ]] || { echo "$name is not in $line"; false; }
  done
  [[ $line != *";MESA_SHADER_CACHE_DISABLE;"* && $line != *";__GL_SHADER_DISK_CACHE_PATH;"* ]]
}

@test "nothing in the tree points Mesa's or NVIDIA's shaders at ~/.cache" {
  local hits
  hits=$(cd "$REPO_ROOT" && git grep -nE '(MESA_SHADER_CACHE_DIR|__GL_SHADER_DISK_CACHE_PATH|MESA_GLSL_CACHE_DIR).*(\.cache|XDG_CACHE_HOME|CacheLocation)' \
    -- src data installer theme tools packaging ':!*.md' | grep -vE '^[^:]+:[0-9]+:[[:space:]]*(#|//|--|;|\*)' || true)
  [ -z "$hits" ] || { echo "$hits"; false; }
  # The session's own file sets both, to the helper's folder.
  grep -qx '  export MESA_SHADER_CACHE_DIR="$nova_shader_cache"' "$REPO_ROOT/data/session/uwsm/10-nova"
  grep -qx '  export __GL_SHADER_DISK_CACHE_PATH="$nova_shader_cache"' "$REPO_ROOT/data/session/uwsm/10-nova"
}
