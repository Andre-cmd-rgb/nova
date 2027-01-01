#!/usr/bin/env bats

# nova-greeter-run: the desktop that was chosen starts as it does from any other
# login screen, in the person's login shell's settings.

load ../test_helper

setup() {
  setup_scratch
  export NOVA_LOGIN_STATE=$SCRATCH/state NOVA_LOGIN_DATA=$SCRATCH/data HOME=$SCRATCH/home
  mkdir -p "$SCRATCH/bin" "$SCRATCH/data"/{wayland-sessions,xsessions} "$NOVA_LOGIN_STATE/people/$(id -un)" "$HOME"
  PATH=$SCRATCH/bin:$PATH
  stub systemd-cat '(($# > 2)) || exec cat >>"$SCRATCH/journal"; echo "log $2"; shift 2; exec "$@"'
  stub desktop 'printf "%s|" "$SETTING" "$@"'
}

teardown() { teardown_scratch; }

stub() { # name body
  printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

entry() { # file exec
  printf '[Desktop Entry]\nName=x\nExec=%s\n[Desktop Action y]\nExec=wrong\n' "$2" >"$SCRATCH/data/$1.desktop"
}

start() { run "$REPO_ROOT/src/login/nova-greeter-run" "$1"; }

@test "the desktop's words, as its entry has them, in bash's login settings" {
  entry wayland-sessions/one "$SCRATCH/bin/desktop --a 'b c' %U \"d  e\""
  echo 'export SETTING=mine' >"$HOME/.bash_profile"
  SHELL=/bin/bash start wayland-sessions/one
  [ "$status" -eq 0 ]
  [ "$output" = "log one
mine|--a|b c|d  e|" ]
  # The login screen asks how long ago it started.
  [ -e "$NOVA_LOGIN_STATE/people/$(id -un)/started" ]
}

@test "a shell it does not know: what ~/.profile sets" {
  entry wayland-sessions/one "$SCRATCH/bin/desktop a"
  printf 'echo a greeting\nexport SETTING=plain\n' >"$HOME/.profile"
  SHELL=/bin/dash start wayland-sessions/one
  [ "$output" = "log one
plain|a|" ]
  # What a profile prints would show on the console, between the two screens.
  for ((i = 0; i < 40; i++)); do [[ ! -s $SCRATCH/journal ]] || break; sleep 0.05; done
  grep -qx 'a greeting' "$SCRATCH/journal"
}

# fish has settings of its own, and reads none of sh's: both count.
@test "fish gets the desktop's words whole, after sh's settings" {
  entry wayland-sessions/one "$SCRATCH/bin/desktop 'b c'"
  echo 'export SETTING=sh' >"$HOME/.profile"
  # A stand-in that takes the words as fish does: -c's first, the rest in $argv.
  stub fish '[[ $1 == --login && $2 == -c && $3 == "exec env \$argv" ]] || exit 9; shift 3; exec env "$@"'
  SHELL=$SCRATCH/bin/fish start wayland-sessions/one
  [ "$output" = "log one
sh|b c|" ]
}

@test "an X11 desktop runs under startx" {
  entry xsessions/old "$SCRATCH/bin/desktop a"
  stub startx 'echo "startx $*"'
  SHELL=/bin/bash start xsessions/old
  [ "$output" = "log old
startx /usr/bin/env $SCRATCH/bin/desktop a" ]
}

@test "Nova too starts in the login shell's settings, as uwsm reads none but sh's" {
  entry wayland-sessions/nova "$SCRATCH/bin/desktop a"
  echo 'export SETTING=mine' >"$HOME/.bash_profile"
  SHELL=/bin/bash start wayland-sessions/nova
  [ "$output" = "log nova
mine|a|" ]
}

@test "no such desktop: an error, and nothing run" {
  start wayland-sessions/gone
  [ "$status" -eq 1 ]
  [[ $output == *"no desktop 'wayland-sessions/gone'"* ]]
}
