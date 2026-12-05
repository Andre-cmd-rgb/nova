#!/usr/bin/env bats

# nova-session-profile: what the user's login shell sets reaches the whole
# session (uwsm's env file evals its lines), and nothing else does: not the
# session's identity, not the profile's output, not a compositor a profile
# starts on the first VT, and not a profile that hangs or fails, which gives
# nothing rather than a session that does not start.

load ../test_helper

bats_require_minimum_version 1.5.0

setup() {
  setup_scratch
  SCRIPT=$REPO_ROOT/data/session/bin/nova-session-profile
  export HOME=$SCRATCH/home
  mkdir -p "$HOME"
}

teardown() {
  [[ ! -f $HOME/bg.pid ]] || kill "$(cat "$HOME/bg.pid")" 2>/dev/null || true
  teardown_scratch
}

# The helper as uwsm's env file runs it: a scratch home, the session's own
# variables already there (greetd's on the first VT). Extra NAME=value words
# go first.
profile() {
  env -i HOME="$HOME" PATH=/usr/local/bin:/usr/bin SHELL="${LOGIN_SHELL-/bin/bash}" \
    XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" NOVA_LOGIN=autologin XDG_SESSION_ID=3 XDG_SEAT=seat0 XDG_VTNR=1 \
    LANG=C.UTF-8 "$@" "$SCRIPT"
}

# The value of <name> once sh has evaluated <lines>, as uwsm's env file does.
evaluated() { # lines name
  sh -c 'eval "$1"; eval "printf %s \"\${$2-unset}\""' _ "$1" "$2"
}

@test "what ~/.bash_profile sets reaches the session, and its PATH, each folder once" {
  cat >"$HOME/.bash_profile" <<'EOF'
export PATH="$HOME/.local/bin:$PATH:/usr/bin"
export NOVA_TEST_TOOL=/opt/tool
echo "Welcome back"
echo "a warning" >&2
EOF
  run --separate-stderr profile
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [[ $output != *Welcome* && $output != *warning* ]]
  [ "$(evaluated "$output" NOVA_TEST_TOOL)" = /opt/tool ]
  path=$(evaluated "$output" PATH)
  [[ $path == "$HOME/.local/bin:"* ]]
  [ "$(tr ':' '\n' <<<"$path" | sort | uniq -d)" = "" ]
}

@test "PATH keeps absolute folders alone: no empty entry, no . and no relative one" {
  echo 'export PATH="$PATH::.:bin:/opt/x/bin"' >"$HOME/.bash_profile"
  run profile
  [ "$status" -eq 0 ]
  path=$(evaluated "$output" PATH)
  [[ :$path: == *:/opt/x/bin:* ]]
  [ -z "$(tr ':' '\n' <<<"$path" | grep -v '^/')" ]
}

@test "a PATH of relative folders alone is left out, not made empty" {
  # One that has an env in it, so that the shell can still say its variables.
  mkdir -p "$HOME/relbin"
  ln -s "$(command -v env)" "$HOME/relbin/env"
  echo 'cd "$HOME"; export PATH=relbin' >"$HOME/.bash_profile"
  run --separate-stderr profile
  [ "$status" -eq 0 ]
  fails grep -q '^command export PATH=' <<<"$output"
  [[ $stderr == *"PATH is left out"* ]]
}

@test "Nova's ~/.bash_profile does not read ~/.profile again for the session, and does for a console" {
  cp "$REPO_ROOT/data/skel/.bash_profile" "$HOME/.bash_profile"
  echo 'export NOVA_TEST_LIST="${NOVA_TEST_LIST:-}:once"' >"$HOME/.profile"
  # uwsm has read ~/.profile before Nova's env file runs.
  run profile NOVA_TEST_LIST=:once
  [ "$status" -eq 0 ]
  fails grep -q 'NOVA_TEST_LIST' <<<"$output"
  run env -i HOME="$HOME" PATH=/usr/bin bash -lc 'printf %s "$NOVA_TEST_LIST"'
  [ "$output" = :once ]
}

@test "the session's identity, the shell's own names and a terminal's are never taken" {
  cat >"$HOME/.bash_profile" <<'EOF'
export NOVA_LOGIN=password XDG_SESSION_ID=99 XDG_CURRENT_DESKTOP=GNOME HOME=/elsewhere
export SHLVL=7 UWSM_TEST=1 __TEST=1 DBUS_SESSION_BUS_ADDRESS=unix:path=/nowhere
export UID EUID SHELLOPTS BASH_ENV=/tmp/x ENV=/tmp/y GPG_TTY=$(tty) IFS=:
export NOVA_TEST_OK=1
EOF
  run profile
  [ "$status" -eq 0 ]
  [ "$(evaluated "$output" NOVA_TEST_OK)" = 1 ]
  fails grep -qE "^command export (NOVA_LOGIN|XDG_SESSION_ID|XDG_CURRENT_DESKTOP|HOME|SHLVL|UWSM_TEST|__TEST|DBUS_SESSION_BUS_ADDRESS|UID|EUID|SHELLOPTS|BASH_ENV|ENV|GPG_TTY|IFS|PWD|_|IN_UWSM_ENV_PRELOADER)=" <<<"$output"
}

@test "Nova's env file runs to its end under sh, whatever a profile exports, and lets no GTK_USE_PORTAL through" {
  # A name readonly in the sh that sources the env file: one of its own
  # (UID), and one ~/.profile made so.
  echo 'readonly NOVA_TEST_RO=1' >"$HOME/.profile"
  echo 'export UID NOVA_TEST_RO=2 GTK_USE_PORTAL=1 NOVA_TEST_OK=1' >"$HOME/.bash_profile"
  sed "s|/usr/lib/nova/bin/nova-session-profile|$SCRIPT|g" "$REPO_ROOT/data/session/uwsm/10-nova" >"$SCRATCH/10-nova"
  run env -i HOME="$HOME" PATH=/usr/local/bin:/usr/bin SHELL=/bin/bash XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" \
    sh -c '. "$HOME/.profile"; . "$1"; echo "end ok=$NOVA_TEST_OK ro=$NOVA_TEST_RO portal=${GTK_USE_PORTAL-unset} path=$NOVA_PATH class=$XDG_SESSION_CLASS"' _ "$SCRATCH/10-nova"
  [ "$status" -eq 0 ]
  [[ $output == *"end ok=1 ro=1 portal=unset path=/usr/share/nova class=user"* ]]
  # A class already set is kept.
  run env -i HOME="$HOME" PATH=/usr/local/bin:/usr/bin XDG_SESSION_CLASS=greeter \
    sh -c '. "$1"; echo "class=$XDG_SESSION_CLASS"' _ "$SCRATCH/10-nova"
  [ "$status" -eq 0 ]
  [[ $output == *"class=greeter"* ]]
}

@test "Nova's env file makes the account's locale.conf the session's locale, whatever came before, and reads it alone" {
  mkdir -p "$HOME/.config"
  printf '# mine\nLANG="it_IT.UTF-8"\nLC_TIME=en_GB.UTF-8  \nLC_ALL=C\nPATH=/nowhere\nLC_PAPER=$(touch $HOME/ran)\n' >"$HOME/.config/locale.conf"
  echo 'export LC_MEASUREMENT=en_US.UTF-8 LANGUAGE=en_US:en' >"$HOME/.bash_profile"
  sed "s|/usr/lib/nova/bin/nova-session-profile|$SCRIPT|g" "$REPO_ROOT/data/session/uwsm/10-nova" >"$SCRATCH/10-nova"
  # The locales made, as `locale -a` names them.
  mkdir -p "$SCRATCH/bin"
  printf '#!/bin/sh\nprintf "C\\nC.utf8\\nPOSIX\\nen_GB.utf8\\nit_IT.utf8\\nsr_RS@latin\\n"\n' >"$SCRATCH/bin/locale"
  chmod +x "$SCRATCH/bin/locale"
  run env -i HOME="$HOME" PATH="$SCRATCH/bin:/usr/bin" SHELL=/bin/bash XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" LANG=en_US.UTF-8 LC_NUMERIC=de_DE.UTF-8 \
    sh -c '. "$1"; echo "lang=$LANG time=$LC_TIME numeric=${LC_NUMERIC-unset} measurement=${LC_MEASUREMENT-unset} language=${LANGUAGE-unset} all=${LC_ALL-unset} paper=${LC_PAPER-unset} path=$PATH"' _ "$SCRATCH/10-nova"
  [ "$status" -eq 0 ]
  [[ $output == *"lang=it_IT.UTF-8 time=en_GB.UTF-8 numeric=unset measurement=unset language=unset all=unset paper=unset path=/usr/lib/nova/bin:$SCRATCH/bin:/usr/bin"* ]]
  [ ! -e "$HOME/ran" ]
  # A locale not made is none: LC_ ones fall to LANG, and LANG to C.UTF-8.
  printf 'LANG=de_DE.UTF-8\nLC_TIME=sr_RS@latin\nLC_PAPER=de_DE.utf8\nLC_NUMERIC=it_IT.utf-8\nLANGUAGE=de:en\n' >"$HOME/.config/locale.conf"
  run env -i HOME="$HOME" PATH="$SCRATCH/bin:/usr/bin" SHELL=/bin/bash LANG=en_US.UTF-8 \
    sh -c '. "$1"; echo "lang=$LANG time=$LC_TIME paper=${LC_PAPER-unset} numeric=$LC_NUMERIC language=$LANGUAGE"' _ "$SCRATCH/10-nova"
  [ "$status" -eq 0 ]
  [[ $output == *"lang=C.UTF-8 time=sr_RS@latin paper=unset numeric=it_IT.utf-8 language=de:en"* ]]
  # Without the file, the locale is the login's, as it was.
  rm "$HOME/.config/locale.conf"
  run env -i HOME="$HOME" PATH=/usr/bin SHELL=/bin/bash LANG=en_US.UTF-8 LC_NUMERIC=de_DE.UTF-8 \
    sh -c '. "$1"; echo "lang=$LANG numeric=$LC_NUMERIC"' _ "$SCRATCH/10-nova"
  [[ $output == *"lang=en_US.UTF-8 numeric=de_DE.UTF-8"* ]]
}

@test "Nova's env file reads locale.conf's lines as nova-launch and nova locale do, and sets no locale sh warns about" {
  mkdir -p "$HOME/.config" "$SCRATCH/bin"
  sed "s|/usr/lib/nova/bin/nova-session-profile|$SCRIPT|g" "$REPO_ROOT/data/session/uwsm/10-nova" >"$SCRATCH/10-nova"
  printf '#!/bin/sh\nprintf "C\\nC.utf8\\nPOSIX\\nen_GB.utf8\\nit_IT.utf8\\n"\n' >"$SCRATCH/bin/locale"
  chmod +x "$SCRATCH/bin/locale"
  # The file nova-launch's and nova locale's tests read too, which says
  # what it sets.
  cp "$BATS_TEST_DIRNAME/fixtures/locale.conf" "$HOME/.config/locale.conf"
  run env -i HOME="$HOME" PATH="$SCRATCH/bin:/usr/bin" SHELL=/bin/bash LANG=en_US.UTF-8 \
    sh -c 'cd "$HOME"; . "$1"; echo "lang=$LANG time=$LC_TIME language=$LANGUAGE"; env | grep "^LC_" | sort | tr "\n" " "' _ "$SCRATCH/10-nova"
  [ "$status" -eq 0 ]
  [[ $output == *"lang=it_IT.UTF-8 time=en_GB.UTF-8 language=it:en"* ]]
  # LC_TIME's, and no other: the lines the file passes over name
  # locales made here, so that it is the reading that leaves them out.
  [ "${lines[-1]}" = "LC_TIME=en_GB.UTF-8 " ]
  [ ! -e "$HOME/ran" ]
  # With a NUL in it, no file: the login's LANG holds, and LC_TIME is none.
  cp "$BATS_TEST_DIRNAME/fixtures/locale-nul.conf" "$HOME/.config/locale.conf"
  run env -i HOME="$HOME" PATH="$SCRATCH/bin:/usr/bin" SHELL=/bin/bash LANG=en_US.UTF-8 \
    sh -c '. "$1"; echo "lang=$LANG time=${LC_TIME-unset}"' _ "$SCRATCH/10-nova"
  [ "$status" -eq 0 ]
  [[ $output == *"lang=en_US.UTF-8 time=unset"* ]]
  # 64 KiB of spaces before a line are taken off in a moment, not in time
  # that grows as the square of their number (some 3 s here).
  { head -c 65500 /dev/zero | tr '\0' ' '; echo LANG=it_IT.UTF-8; } >"$HOME/.config/locale.conf"
  run timeout 1.5 env -i HOME="$HOME" PATH="$SCRATCH/bin:/usr/bin" SHELL=/bin/bash LANG=en_US.UTF-8 \
    sh -c '. "$1"; echo "lang=$LANG"' _ "$SCRATCH/10-nova"
  [ "$status" -eq 0 ]
  [[ $output == *"lang=it_IT.UTF-8"* ]]
  # A locale glibc has not made is never set, not even for a moment: sh
  # would say "setlocale: LC_TIME: cannot change locale" into the login.
  # (The login brings a LANG, as greetd's does, so that Arch's locale.sh
  # does not set the file's first.)
  printf 'LANG=C.UTF-8\nLC_TIME=zz_ZZ.UTF-8\n' >"$HOME/.config/locale.conf"
  run env -i HOME="$HOME" PATH="$SCRATCH/bin:/usr/bin" SHELL=/bin/bash LANG=C.UTF-8 \
    sh -c '. "$1"; echo "lang=$LANG time=${LC_TIME-unset}"' _ "$SCRATCH/10-nova"
  [ "$status" -eq 0 ]
  [[ $output == *"lang=C.UTF-8 time=unset"* ]]
  [[ $output != *setlocale* ]]
}

@test "Nova's env file reads only a regular locale.conf of 64 KiB at most, and the login goes on" {
  mkdir -p "$HOME/.config"
  sed "s|/usr/lib/nova/bin/nova-session-profile|$SCRIPT|g" "$REPO_ROOT/data/session/uwsm/10-nova" >"$SCRATCH/10-nova"
  conf=$HOME/.config/locale.conf
  login() {
    run timeout 10 env -i HOME="$HOME" PATH=/usr/bin SHELL=/bin/bash LANG=en_US.UTF-8 \
      sh -c '. "$1"; echo "lang=$LANG"' _ "$SCRATCH/10-nova"
    [ "$status" -eq 0 ]
    [[ $output == *"lang=en_US.UTF-8"* ]]
  }
  # A FIFO no one writes to, a device that never ends and a link to it:
  # read, each would hold the login up.
  mkfifo "$conf"
  login
  rm "$conf"
  ln -s /dev/zero "$conf"
  login
  rm "$conf"
  # Bigger than 64 KiB: none, its first line too.
  { echo LANG=C.UTF-8; head -c 65536 /dev/zero | tr '\0' '#'; } >"$conf"
  login
}

@test "a profile that starts a compositor on the first VT does not start one here" {
  printf '#!/bin/sh\ntouch "$HOME/compositor-ran"\nsleep 30\n' >"$HOME/compositor"
  chmod +x "$HOME/compositor"
  cat >"$HOME/.bash_profile" <<'EOF'
if [ -z "$WAYLAND_DISPLAY" ] && [ "${XDG_VTNR:-0}" -eq 1 ]; then exec "$HOME/compositor"; fi
[ "${IN_UWSM_ENV_PRELOADER:-}" = true ] && export NOVA_TEST_UWSM_SEEN=1
export NOVA_TEST_AFTER=1
EOF
  run profile
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/compositor-ran" ]
  [ "$(evaluated "$output" NOVA_TEST_AFTER)" = 1 ]
  [ "$(evaluated "$output" NOVA_TEST_UWSM_SEEN)" = 1 ]
}

@test "a value with quotes, a dollar sign and a newline comes through as it was" {
  cat >"$HOME/.bash_profile" <<'EOF'
export NOVA_TEST_TRICKY="it's \"quoted\" \$HOME & \`x\`
line two"
EOF
  run profile
  [ "$status" -eq 0 ]
  want=$(printf '%s\n%s' "it's \"quoted\" \$HOME & \`x\`" "line two")
  [ "$(evaluated "$output" NOVA_TEST_TRICKY)" = "$want" ]
}

@test "a value that is not UTF-8 is left out, and said" {
  printf 'export NOVA_TEST_BAD=$(printf "\\377")\nexport NOVA_TEST_OK=1\n' >"$HOME/.bash_profile"
  run --separate-stderr profile
  [ "$status" -eq 0 ]
  fails grep -q NOVA_TEST_BAD <<<"$output"
  [ "$(evaluated "$output" NOVA_TEST_OK)" = 1 ]
  [[ $stderr == *"NOVA_TEST_BAD is left out"* ]]
}

@test "what the session has already, unchanged, is not said again" {
  echo 'export NOVA_TEST_SAME=1 NOVA_TEST_NEW=1' >"$HOME/.bash_profile"
  run profile NOVA_TEST_SAME=1
  [ "$status" -eq 0 ]
  fails grep -q 'NOVA_TEST_SAME=' <<<"$output"
  grep -qx "command export NOVA_TEST_NEW='1'" <<<"$output"
}

@test "a profile that hangs gives nothing, in its time, and says so" {
  echo 'export NOVA_TEST_NEVER=1; sleep 30' >"$HOME/.bash_profile"
  start=$SECONDS
  run --separate-stderr profile NOVA_PROFILE_TIMEOUT=1
  [ "$status" -eq 0 ]
  ((SECONDS - start < 5))
  [ -z "$output" ]
  [[ $stderr == *"did not finish within 1s"* ]]
}

@test "a profile that leaves something running, or takes fd 3 for itself, is read at once" {
  echo 'exec 3>/dev/null; sleep 30 & echo $! >"$HOME/bg.pid"; export NOVA_TEST_AFTER=1' >"$HOME/.bash_profile"
  start=$SECONDS
  run profile
  [ "$status" -eq 0 ]
  ((SECONDS - start < 4))
  [ "$(evaluated "$output" NOVA_TEST_AFTER)" = 1 ]
}

@test "a profile that exits before it is read gives nothing, and says so" {
  echo 'export NOVA_TEST_NEVER=1; exit 3' >"$HOME/.bash_profile"
  run --separate-stderr profile
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [[ $stderr == *"ended with status 3"* ]]
}

@test "a login shell that is not one it knows, or not there, is not run" {
  printf '#!/bin/sh\ntouch "$HOME/ran"\n' >"$SCRATCH/csh"
  chmod +x "$SCRATCH/csh"
  for shell in "$SCRATCH/csh" /usr/bin/nologin "$SCRATCH/missing/bash"; do
    LOGIN_SHELL=$shell run profile
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
  [ ! -e "$HOME/ran" ]
}

@test "with no SHELL, the account's own login shell is the one" {
  echo 'export NOVA_TEST_OK=1' >"$HOME/.bash_profile"
  account=$(getent passwd "$(id -un)" | cut -d: -f7)
  LOGIN_SHELL='' run profile
  [ "$status" -eq 0 ]
  case ${account##*/} in
    bash) [ "$(evaluated "$output" NOVA_TEST_OK)" = 1 ] ;;
    *) needs "an account whose login shell is bash, not ${account##*/}, which does not read ~/.bash_profile" ;;
  esac
}

@test "Nova's uwsm env file is plain sh, and runs the helper first" {
  run sh -n "$REPO_ROOT/data/session/uwsm/10-nova"
  [ "$status" -eq 0 ]
  first=$(grep -vE '^[[:space:]]*(#|$)' "$REPO_ROOT/data/session/uwsm/10-nova" | head -n 2)
  [[ $first == *"/usr/lib/nova/bin/nova-session-profile"* ]]
}
