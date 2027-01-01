#!/usr/bin/env bats

# install.sh as the person who runs it meets it: what it refuses, what it
# says, and that half of it does nothing. What it does as root is tried on a
# whole computer (computer, beside this).

load ../test_helper

setup() {
  setup_scratch
  mkdir "$SCRATCH/bin"
  export CALLS="$SCRATCH/calls"
  : >"$CALLS"
  PATH="$SCRATCH/bin:$PATH"
  stub sudo 'echo "sudo" >>"$CALLS"'
  stub curl 'echo "curl $*" >>"$CALLS"'
  stub pacman 'case "$*" in "-Qq nova") exit 1 ;; esac; exit 1'
  stub pacman-conf 'echo cachyos'
  stub df 'printf "Avail\n 90000M\n"'
  # Each function by itself, without the last line that starts it all.
  source <(sed '$d' "$REPO_ROOT/install.sh")
  set +u
  files=()
}

teardown() { teardown_scratch; }

stub() { # name body
  printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

run_install() { run setsid -w bash "$REPO_ROOT/install.sh" "$@" </dev/null; }

@test "the last line, and only it, starts anything" {
  [ "$(tail -n 1 "$REPO_ROOT/install.sh")" = 'main "$@"' ]
  size=$(stat -c %s "$REPO_ROOT/install.sh")
  for ((cut = 100; cut < size - 11; cut += 331)); do
    head -c "$cut" "$REPO_ROOT/install.sh" | setsid -w bash -s -- --yes >/dev/null 2>&1 || true
  done
  [ ! -s "$CALLS" ]
}

@test "the key it trusts is the one in nova-keyring" {
  [ "$key:4:" = "$(cat "$REPO_ROOT/packaging/nova-keyring/nova-trusted")" ]
  grep -q "$key" "$REPO_ROOT/src/cli/bin/nova-remove"
}

@test "with --yes it asks nothing, and says what it will do in a few lines" {
  run_install --yes
  [ "$status" -eq 0 ]
  [[ $output == *"install Nova and what it needs"* ]]
  [[ $output == *"nova remove"* ]]
  [[ $output != *$'\e'* ]]
  grep -qx sudo "$CALLS"
  [ "$(wc -l <<<"$output")" -le 14 ]
}

@test "with nobody to ask it does nothing" {
  run_install
  [ "$status" -eq 1 ]
  [[ $output == *"--yes"* ]]
  fails grep -qx sudo "$CALLS"
}

@test "a password not given changes nothing, and says so" {
  stub sudo 'exit 1'
  run_install --yes
  [ "$status" -eq 1 ]
  [[ $output == *"Nothing was changed."* ]]
}

@test "without the network it stops before the password" {
  stub curl 'exit 6'
  run_install --yes
  [ "$status" -eq 1 ]
  [[ $output == *"Is the network on?"* ]]
  fails grep -qx sudo "$CALLS"
}

@test "packages from a clone need no repository, and have to be there" {
  : >"$SCRATCH/nova.pkg.tar.zst"
  run_install --yes --package "$SCRATCH/nova.pkg.tar.zst"
  [ "$status" -eq 0 ]
  [[ $output != *repository* ]]
  fails grep -q curl "$CALLS"
  run_install --yes --package "$SCRATCH/gone.pkg.tar.zst"
  [ "$status" -eq 1 ]
  [[ $output == *"gone.pkg.tar.zst cannot be read"* ]]
}

@test "too little room, another processor and another system are refused" {
  stub df 'printf "Avail\n 1200M\n"'
  run_install --yes
  [ "$status" -eq 1 ]
  [[ $output == *"1200MB is free"* ]]
  stub uname 'echo aarch64'
  run_install --yes
  [ "$status" -eq 1 ]
  [[ $output == *"aarch64"* ]]
  rm "$SCRATCH/bin/uname" "$SCRATCH/bin/df"
  # This computer is a CachyOS: only the last check can tell it from Arch.
  if [[ $(. /etc/os-release && echo "$ID") != cachyos ]]; then
    stub pacman-conf 'echo core'
    run_install --yes
    [ "$status" -eq 1 ]
    [[ $output == *"a desktop for CachyOS"* ]]
  fi
}

@test "the progress line stays one line, and grows from empty to full" {
  live=yes bar='#' wide=28 accent='' soft='' off=''
  [[ $(progress 0 'Downloading, 0 of 9 MB') == $'\r\e[K  ############################  Downloading, 0 of 9 MB' ]]
  accent='<' soft='|' off='>'
  [[ $(progress 50 x) == $'\r\e[K  <##############|##############>  x' ]]
  [[ $(progress 100 x) == $'\r\e[K  <############################|>  x' ]]
}

@test "in a narrow window the line does not wrap" {
  live=yes bar='#' wide=10 accent='<' soft='|' off='>'
  [[ $(progress 50 x) == $'\r\e[K  <#####|#####>  x' ]]
  command -v script >/dev/null || needs "script"
  for columns in 30 50 65 66 120; do
    SHELL=/bin/bash run script -qec "stty cols $columns; TERM=xterm; source <(sed '\$d' '$REPO_ROOT/install.sh'); looks; progress 50 'Installing, 1234 of 1234 packages'" /dev/null
    line=$(sed $'s/\e\\[[0-9;]*[A-Za-z]//g; s/\r//g' <<<"$output")
    ((columns < 38 || ${#line} < columns)) || { echo "$columns: ${#line} wide"; false; }
  done
}

@test "into a file, each step is a line, once" {
  live='' at=''
  run eval 'progress 1 "Downloading, 1 of 9 MB"; progress 2 "Downloading, 2 of 9 MB"; progress 50 Finishing'
  [ "$output" = $'  Downloading\n  Finishing' ]
}

@test "the apps it chooses for a computer that has none are optional packages of Nova's" {
  optional=$(bash -c 'source "$1" && printf "%s\n" "${optdepends[@]%%:*}"' _ "$REPO_ROOT/packaging/nova/PKGBUILD")
  apps=$(sed -nE 's/^.*extra\+=\(([^)]+)\).*/\1/p' "$REPO_ROOT/install.sh")
  [ "$(wc -w <<<"$apps")" -ge 5 ]
  for app in $apps; do
    grep -qxF "$app" <<<"$optional" || { echo "$app is no optdepends"; false; }
  done
}
