#!/usr/bin/env bats

# nova version, and nova --version: which Nova this is, from the installed
# nova package, the running kernel and the Arch snapshot nova update pinned.

load ../test_helper

setup() {
  setup_scratch
  export PKGVER="$SCRATCH/pkgver" NOVA_MIRRORLIST="$SCRATCH/nova-mirrorlist"
  mkdir -p "$SCRATCH/bin"
  printf '#!/bin/bash\n[[ $* == "-Q nova" && -s $PKGVER ]] && echo "nova $(cat "$PKGVER")"\n' >"$SCRATCH/bin/pacman"
  printf '#!/bin/bash\n[[ $* == -r ]] && echo 7.3.6-arch-nova\n' >"$SCRATCH/bin/uname"
  chmod +x "$SCRATCH/bin/pacman" "$SCRATCH/bin/uname"
  export PATH="$SCRATCH/bin:$PATH"
  printf '# Managed by nova update; the next update rewrites this file.\n# nova-release: v1.0.0\n# arch-date: 2026/12/01\nServer = https://archive.archlinux.org/repos/2026/12/01/$repo/os/$arch\n' \
    >"$NOVA_MIRRORLIST"
}

teardown() { teardown_scratch; }

version() { "$REPO_ROOT/src/cli/bin/nova-version" "$@"; }

@test "the release, the kernel and the Arch snapshot, a line each" {
  echo 1.0.0-1 >"$PKGVER"
  run version
  [ "$status" -eq 0 ]
  [ "$output" = $'Nova 1.0.0\nKernel 7.3.6-arch-nova\nArch snapshot 2026/12/01' ]
}

@test "the version is written as its release is named" {
  local pkgver want
  while read -r pkgver want; do
    echo "$pkgver-1" >"$PKGVER"
    run version --short
    [ "$status" -eq 0 ]
    [ "$output" = "$want" ] || { echo "$pkgver: $output, not $want"; false; }
  done <<'CASES'
1.0.0 1.0.0
1.0.0rc.17 1.0.0-rc.17
1.0.0beta.1 1.0.0-beta.1
1.0.10 1.0.10
1.1.0rc.2+3.g5f3e2a1 1.1.0-rc.2+3.g5f3e2a1
0.0.0+12.g5f3e2a1 0.0.0+12.g5f3e2a1
CASES
  # The pkgrel goes, whatever it is.
  echo 1.0.1-3 >"$PKGVER"
  [ "$(version --short)" = 1.0.1 ]
}

@test "a system nova update pinned no snapshot for leaves the line out" {
  echo 1.0.0rc.17-1 >"$PKGVER"
  rm "$NOVA_MIRRORLIST"
  run version
  [ "$status" -eq 0 ]
  [ "$output" = $'Nova 1.0.0-rc.17\nKernel 7.3.6-arch-nova' ]
}

@test "without the nova package it says so, and fails" {
  : >"$PKGVER"
  run version
  [ "$status" -eq 1 ]
  [[ $output == *"the nova package is not installed"* ]]
  run version --json
  [ "$status" -eq 2 ]
}

@test "nova --version and nova version run it, and the help lists it" {
  echo 1.0.0-1 >"$PKGVER"
  export NOVA_BIN="$REPO_ROOT/src/cli/bin"
  run "$REPO_ROOT/src/cli/nova" --version
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "Nova 1.0.0" ]
  run "$REPO_ROOT/src/cli/nova" version --short
  [ "$output" = 1.0.0 ]
  run "$REPO_ROOT/src/cli/nova" --help
  [[ $output == *"nova --version"* ]]
  run "$REPO_ROOT/src/cli/nova" help
  [[ $output =~ (^|$'\n')"  version "+"Say which Nova this is" ]]
}
