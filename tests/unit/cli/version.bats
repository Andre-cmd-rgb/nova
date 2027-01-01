#!/usr/bin/env bats

# nova version: Nova's, and those of what it stands on.

load ../test_helper

setup() {
  setup_scratch
  mkdir "$SCRATCH/bin"
  export PATH="$SCRATCH/bin:$PATH" PACKAGES=$SCRATCH/packages
  printf '#!/bin/bash\n[[ $1 == -Q ]] && grep "^$2 " "$PACKAGES"\n' >"$SCRATCH/bin/pacman"
  printf '#!/bin/bash\n[[ $* == -r ]] && echo 7.4.1-2-cachyos\n' >"$SCRATCH/bin/uname"
  chmod +x "$SCRATCH"/bin/*
  printf '%s\n' 'nova 2.0.0rc.1-3' 'hyprland 0.57.2-1.1' 'quickshell 1:0.3.1-2' 'qt6-base 6.11.0-1' >"$PACKAGES"
}

teardown() { teardown_scratch; }

version() { "$REPO_ROOT/src/cli/bin/nova-version" "$@"; }

@test "each version as its maker writes it, a line each" {
  run version
  [ "$status" -eq 0 ]
  [ "$output" = $'Nova 2.0.0rc.1\nHyprland 0.57.2\nQuickshell 0.3.1\nQt 6.11.0\nKernel 7.4.1-2-cachyos' ]
}

@test "a package that is not there has no line, and without Nova's there is no answer" {
  sed -i /quickshell/d "$PACKAGES"
  run version
  [ "$status" -eq 0 ]
  [[ $output != *Quickshell* ]]
  sed -i /nova/d "$PACKAGES"
  run version
  [ "$status" -eq 1 ]
  [[ $output == *"the nova package is not installed"* ]]
}

@test "nova --version is the same" {
  NOVA_BIN="$REPO_ROOT/src/cli/bin" run "$REPO_ROOT/src/cli/nova" --version
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "Nova 2.0.0rc.1" ]
  run version --short
  [ "$status" -eq 2 ]
}
