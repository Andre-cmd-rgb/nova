#!/usr/bin/env bats

# nova-greeter-session with stand-ins for Hyprland, Quickshell and agreety: it
# hands over to the chosen desktop, tries again what stops, and where nothing
# shows in time there is a text login. Nobody is locked out.

load ../test_helper

setup() {
  setup_scratch
  export NOVA_ROOT=$SCRATCH/root NOVA_LOGIN_STATE=$SCRATCH/state NOVA_LIB=$SCRATCH/lib NOVA_PATH=$SCRATCH/share
  export NOVA_GREETER_PATIENCE=3
  export greeter_session=$REPO_ROOT/data/session/bin/nova-greeter-session
  mkdir -p "$SCRATCH/bin" "$NOVA_LIB" "$NOVA_LOGIN_STATE/greeter"
  PATH=$SCRATCH/bin:$PATH
  stub systemd-cat 'shift 2; exec "$@"'
  # Hyprland runs its start hook, and stays until it is told to go.
  stub Hyprland 'echo "$HYPRLAND_NO_SD_VARS $*" >>"$SCRATCH/hyprland"
"$greeter_session" --client &
trap "kill $! 2>/dev/null; exit 0" TERM
while sleep 0.05; do :; done'
  # As the real one: what it makes of CachyOS's /etc/issue, then its question.
  stub agreety 'echo "$*" >"$SCRATCH/agreety"; echo "CachyOS{PRETTY_NAME}"; echo "computer login: " >&2'
  stub systemctl ''
  stub nova-greeter-list 'echo "{\"last\":\"ada\"}"' "$NOVA_LIB"
}

teardown() {
  pkill -f "$SCRATCH" 2>/dev/null || true
  teardown_scratch
}

stub() { # name body [folder]
  printf '#!/bin/bash\n%s\n' "$2" >"${3:-$SCRATCH/bin}/$1"
  chmod +x "${3:-$SCRATCH/bin}/$1"
}

# A login screen that shows, and lets ada in to Plasma.
lets_in='printf "ada\twayland-sessions/plasma\t1\n" >"$NOVA_GREETER/choice"
echo "$NOVA_THEME_DIR" >"$SCRATCH/theme"
echo ready >"$NOVA_GREETER/say"
echo launched >"$NOVA_GREETER/say"'

@test "a login ends it cleanly, for greetd to start the desktop, and the choice is kept" {
  printf 'bob\twayland-sessions/nova\t0\nada\twayland-sessions/nova\t0\n' >"$NOVA_LOGIN_STATE/greeter/last"
  stub quickshell "$lets_in"
  run timeout 20 "$greeter_session"
  [ "$status" -eq 0 ]
  [ ! -e "$SCRATCH/agreety" ]
  # Last in the file, as the last to log in, and once.
  [ "$(cat "$NOVA_LOGIN_STATE/greeter/last")" = "bob	wayland-sessions/nova	0
ada	wayland-sessions/plasma	1" ]
  # In the colours of who logged in last.
  [[ $(cat "$SCRATCH/theme") == */looks/ada ]]
  # No session of systemd's, whose units are the desktop's.
  [ "$(cat "$SCRATCH/hyprland")" = "1 --config $NOVA_PATH/greeter/hyprland.lua" ]
  [[ $output != *"Log in here"* ]]
}

# Its palette's black, as a console that shows between two screens draws it.
@test "the console has the colour the desktop begins on, and its own black again for a text login" {
  stub nova-greeter-list 'echo "{\"last\": \"ada\", \"people\": [{\"id\": \"ada\", \"ground\": \"#102030\"}, {\"id\": \"bob\", \"ground\": \"#405060\"}]}"' "$NOVA_LIB"
  sed -i '2i echo "$NOVA_GREETER_GROUND" >"$SCRATCH/ground"' "$SCRATCH/bin/Hyprland"
  stub quickshell "${lets_in//ada\\twayland-sessions\/plasma/bob\\twayland-sessions\/nova}"
  run timeout 20 "$greeter_session"
  [ "$status" -eq 0 ]
  # A character too, without which the kernel would not draw the console.
  [[ $output == *$'\e]P0102030\e[2J\e[30m.'*$'\e]P0405060\e[2J\e[30m.'* ]]
  [ "$(cat "$SCRATCH/ground")" = '#102030' ]
  # Another desktop begins on black.
  stub quickshell "$lets_in"
  run timeout 20 "$greeter_session"
  [[ $output == *$'\e]P0102030\e[2J'*$'\e]P0000000\e[2J'* ]]
  stub Hyprland 'exit 1'
  run timeout 20 "$greeter_session"
  [[ $output == *$'\e]P0102030\e[2J'*$'\e]R'*'could not start'* ]]
}

@test "the displays are as whoever logged in last set them" {
  stub nova-greeter-list 'echo "{\"last\": \"bob\", \"people\": [{\"id\": \"ada\", \"displays\": [{\"output\": \"eDP-1\", \"mode\": \"1x1@1\", \"scale\": 2, \"transform\": 0}]},
    {\"id\": \"bob\", \"displays\": [{\"output\": \"desc:A B 1\", \"mode\": \"2560x1440@60\", \"scale\": 1.25, \"transform\": 1}]}]}"' "$NOVA_LIB"
  sed -i '2i cp "$XDG_RUNTIME_DIR/nova-greeter/displays" "$SCRATCH/displays"' "$SCRATCH/bin/Hyprland"
  stub quickshell "$lets_in"
  run timeout 20 "$greeter_session"
  [ "$status" -eq 0 ]
  [ "$(cat "$SCRATCH/displays")" = "2560x1440@60	1.25	1	desc:A B 1" ]
}

@test "it starts no portals: Hyprland's would crash as the login screen ends" {
  stub systemctl 'echo "$*" >>"$SCRATCH/systemctl"'
  stub quickshell "$lets_in"
  run timeout 20 "$greeter_session"
  [ "$status" -eq 0 ]
  grep -q 'user.*runtime.*mask xdg-desktop-portal.service' "$SCRATCH/systemctl"
}

@test "nothing on the screen in time: a text login, with a word on why" {
  stub quickshell 'exec sleep 15 >/dev/null 2>&1 3>&-'
  SECONDS=0
  run timeout 20 "$greeter_session"
  [ "$status" -eq 0 ]
  ((SECONDS < 10))
  [ "$(cat "$SCRATCH/agreety")" = '--cmd "$SHELL" -l' ]
  [[ $output == *"login screen could not start"*"journalctl -b -t nova-greeter"*"nova login off"*"computer login:"* ]]
  [[ $output != *PRETTY_NAME* ]]
}

@test "a cold start off a slow disk, in which all gets on, is waited for" {
  mv "$SCRATCH/bin/Hyprland" "$SCRATCH/bin/quick"
  stub Hyprland 'sleep 2; exec quick "$@"'
  stub quickshell "sleep 2; $lets_in"
  run timeout 20 "$greeter_session"
  [ "$status" -eq 0 ]
  [ ! -e "$SCRATCH/agreety" ]
  grep -q '^ada' "$NOVA_LOGIN_STATE/greeter/last"
}

@test "no Hyprland, or one that will not start: a text login" {
  stub Hyprland 'exit 1'
  run timeout 20 "$greeter_session"
  [ "$status" -eq 0 ]
  [ -s "$SCRATCH/agreety" ]
  rm "$SCRATCH/bin/Hyprland" "$SCRATCH/agreety"
  stub systemd-cat 'exit 127'
  run timeout 20 "$greeter_session"
  [ "$status" -eq 0 ]
  [ -s "$SCRATCH/agreety" ]
}

@test "nobody to log in, or no desktop to start: a text login at once" {
  for found in '{"people": [], "desktops": [{}]}' '{"people": [{}], "desktops": []}' ''; do
    rm -f "$SCRATCH/agreety"
    stub nova-greeter-list "echo '$found'" "$NOVA_LIB"
    SECONDS=0
    run timeout 20 "$greeter_session"
    [ "$status" -eq 0 ]
    ((SECONDS < 2))
    [ -s "$SCRATCH/agreety" ]
    [ ! -e "$SCRATCH/hyprland" ]
  done
}

@test "on a full disk a login goes on, and the choices kept before stay" {
  echo 'bob	wayland-sessions/nova	0' >"$NOVA_LOGIN_STATE/greeter/last"
  ln -s /dev/full "$NOVA_LOGIN_STATE/greeter/last.new"
  stub quickshell "$lets_in"
  run timeout 20 "$greeter_session"
  [ "$status" -eq 0 ]
  [ ! -e "$SCRATCH/agreety" ]
  [ "$(cat "$NOVA_LOGIN_STATE/greeter/last")" = 'bob	wayland-sessions/nova	0' ]
}

@test "a Hyprland that hangs is ended for the text login" {
  stub Hyprland 'trap "" TERM; echo $$ >"$SCRATCH/pid"; while :; do sleep 0.1; done'
  run timeout 20 "$greeter_session"
  [ "$status" -eq 0 ]
  [ -s "$SCRATCH/agreety" ]
  fails running "$(cat "$SCRATCH/pid")"
  # Nothing of the shell's own over the login prompt.
  [[ $output != *Killed* ]]
}

@test "a login screen that stops comes back, and takes a login" {
  stub quickshell "if [[ ! -e \$SCRATCH/once ]]; then touch \"\$SCRATCH/once\"; echo ready >\"\$NOVA_GREETER/say\"; sleep 0.3; exit 1; fi
$lets_in"
  run timeout 20 "$greeter_session"
  [ "$status" -eq 0 ]
  [ ! -e "$SCRATCH/agreety" ]
  grep -q '^ada' "$NOVA_LOGIN_STATE/greeter/last"
  [ "$(wc -l <"$SCRATCH/hyprland")" -eq 2 ]
}

@test "the last word of one that is gone is not in the way of the next" {
  runtime=$XDG_RUNTIME_DIR/nova-greeter
  mkdir -p "$runtime"
  mkfifo "$runtime/say"
  exec {pipe}<>"$runtime/say"
  # The next one begins while this one ends, and is about to make its pipe.
  stub quickshell 'rm -r "$NOVA_GREETER" && mkdir "$NOVA_GREETER"'
  timeout 20 "$greeter_session" --client
  [ ! -e "$runtime/say" ]
  read -r -t 1 word <&"$pipe"
  [ "$word" = up ]
  read -r -t 1 word <&"$pipe"
  [ "$word" = failed ]
}

@test "one that keeps stopping makes room for a text login" {
  stub quickshell 'echo ready >"$NOVA_GREETER/say"; sleep 0.2; exit 1'
  run timeout 30 "$greeter_session"
  [ "$status" -eq 0 ]
  [ -s "$SCRATCH/agreety" ]
  [[ $output == *"login screen keeps stopping"* ]]
  [ "$(wc -l <"$SCRATCH/hyprland")" -eq 3 ]
}

@test "after nova login off it ends at once, for the other login screen" {
  mkdir -p "$NOVA_ROOT/run/systemd/system"
  touch "$NOVA_ROOT/run/systemd/system/nova-login.service"
  run timeout 20 "$greeter_session"
  [ "$status" -eq 1 ]
  [ ! -e "$SCRATCH/hyprland" ]
  [ ! -e "$SCRATCH/agreety" ]
}

@test "ended by greetd, it takes its Hyprland along" {
  stub quickshell 'echo ready >"$NOVA_GREETER/say"; exec sleep 15 >/dev/null 2>&1 3>&-'
  stub Hyprland 'echo $$ >"$SCRATCH/pid"
"$greeter_session" --client &
trap "kill $!; exit 0" TERM
touch "$SCRATCH/up"
while sleep 0.05; do :; done'
  "$greeter_session" >/dev/null 3>&- &
  for ((i = 0; i < 100; i++)); do [[ ! -e $SCRATCH/up ]] || break; sleep 0.05; done
  sleep 0.3
  kill -TERM $!
  wait $! || true
  for ((i = 0; i < 40; i++)); do running "$(cat "$SCRATCH/pid")" || break; sleep 0.05; done
  fails running "$(cat "$SCRATCH/pid")"
}

@test "greetd's settings name files that are there, and log nobody in by itself" {
  toml=$REPO_ROOT/data/session/greetd/config.toml
  fails grep -q initial_session "$toml"
  grep -qx 'command = "/usr/lib/nova/bin/nova-greeter-session"' "$toml"
  for service in $(sed -n 's/^service = "\(.*\)"/\1/p' "$toml"); do
    [ -f "$REPO_ROOT/data/session/pam.d/$service" ]
  done
}

# Each account's login goes by the system's rules, faillock's among them, and no
# account gets in without them.
@test "a login goes through the system's own PAM stack, and the greeter's lets nobody in" {
  pam=$REPO_ROOT/data/session/pam.d
  for kind in auth account password session; do
    grep -qE "^$kind +include +system-login\$" "$pam/nova-greeter"
  done
  fails grep -qE '^-?auth +(sufficient|\[)' "$pam/nova-greeter"
  # Not there on every computer, and no error where it is not.
  fails grep -E '^[a-z].*(gnome_keyring|kwallet)' "$pam/nova-greeter"
  grep -qE '^password +required +pam_deny.so$' "$pam/nova-greeter-session"
}

@test "a setting that Hyprland no longer knows leaves the login screen to start" {
  run lua - "$REPO_ROOT/data/session/greeter/greeter-hyprland.lua" <<'LUA'
hl = setmetatable({ on = function(event) print(event) end }, { __index = function() error("refused") end })
pcall(dofile, arg[1])
LUA
  [ "$output" = hyprland.start ]
}

@test "Hyprland takes the login screen's settings, each of them" {
  [[ -x /usr/bin/Hyprland ]] || needs hyprland
  run timeout 20 /usr/bin/Hyprland --verify-config --config "$REPO_ROOT/data/session/greeter/greeter-hyprland.lua"
  echo "$output"
  [ "$status" -eq 0 ]
}
