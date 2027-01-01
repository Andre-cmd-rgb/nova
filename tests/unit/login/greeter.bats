#!/usr/bin/env bats

# The login screen whole: nova-greeter-session, Quickshell and the real QML on a
# display with no screen, with a stand-in for greetd on the other end, and a
# person at the keyboard (fixtures/hands.qml). Pictures of it, for a look, go to
# $NOVA_SHOTS/login.

load ../test_helper

setup() {
  setup_scratch
  installed=${NOVA_ROOT:-/tmp/nova-root}/usr/share/nova
  engine=${CARGO_TARGET_DIR:-$REPO_ROOT/target}/release/nova-theme
  [[ -d $installed/wallpapers && -x $engine ]] || needs "an installed tree and a built nova-theme"
  command -v sway >/dev/null && command -v grim >/dev/null || needs "sway and grim"
  command -v quickshell >/dev/null || needs quickshell
  unset NOVA_ROOT
  export PICTURES=${NOVA_SHOTS:-/tmp/nova-shots}/login REQUESTS=$SCRATCH/requests GREETD_SOCK=$SCRATCH/greetd.sock
  export NOVA_LOGIN_STATE=$SCRATCH/state NOVA_LOGIN_DATA=$SCRATCH/data NOVA_LOGIN_ICONS=$SCRATCH/icons
  export NOVA_PATH=$SCRATCH/share NOVA_LIB=$REPO_ROOT/src/login NOVA_GREETER_PATIENCE=20
  export DBUS_SYSTEM_BUS_ADDRESS=unix:path=$SCRATCH/no-bus HOME=$SCRATCH/home XDG_STATE_HOME=$SCRATCH/home/.local/state
  export greeter_session=$REPO_ROOT/data/session/bin/nova-greeter-session
  mkdir -p "$PICTURES" "$SCRATCH"/{bin,home,data/wayland-sessions,icons} "$NOVA_PATH/shell" "$NOVA_LOGIN_STATE"/{people,greeter}
  PATH=$SCRATCH/bin:$PATH
  for part in Commons Ui services plugins; do ln -s "$REPO_ROOT/src/shell/$part" "$NOVA_PATH/shell/$part"; done
  for part in themes templates wallpapers greeter; do ln -s "$installed/$part" "$NOVA_PATH/$part"; done
  cp "$BATS_TEST_DIRNAME/fixtures/hands.qml" "$NOVA_PATH/shell/greeter.qml"
  stub systemd-cat 'shift 2; exec "$@" >>"$SCRATCH/log" 2>&1'
  # Hyprland needs a graphics card; sway draws without one.
  stub Hyprland 'export WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 LIBGL_ALWAYS_SOFTWARE=1
exec sway -c "$SCRATCH/sway.conf"'
  stub hyprctl 'echo "$*" >>"$SCRATCH/hyprctl"'
  stub nova-theme-apply :
  # The theme engine's decoder runs as it is: a container has no sandbox to give.
  stub nova-sandboxed 'shift 2; exec "$@"'
  export NOVA_SANDBOXED=$SCRATCH/bin/nova-sandboxed
  stub agreety 'echo "a text login" >>"$SCRATCH/log"; exit 9'
  ln -s "$engine" "$SCRATCH/bin/nova-theme"
  desktops Nova
  people 'ada:1000:Ada Lovelace'
  screen 1920x1080 1
  "$BATS_TEST_DIRNAME/fixtures/greetd" "$GREETD_SOCK" "$REQUESTS" 3>&- &
  greetd=$!
}

teardown() {
  kill "$greetd" 2>/dev/null || true
  [[ -n ${BATS_TEST_COMPLETED:-} ]] || cat "$REQUESTS" "$SCRATCH/log" 2>/dev/null || true
  teardown_scratch
}

stub() { # name body
  printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

screen() { # {resolution scale}...
  local number=0
  {
    printf 'default_border none\nexec %s --client\n' "$greeter_session"
    while (($# > 1)); do
      printf 'output HEADLESS-%s resolution %s scale %s\n' $((++number)) "$1" "$2"
      shift 2
    done
  } >"$SCRATCH/sway.conf"
  export WLR_HEADLESS_OUTPUTS=$number
}

desktops() { # name...
  local name file
  for name; do
    file=${name,,}
    printf '[Desktop Entry]\nName=%s\nExec=x\nDesktopNames=%s\n' "$name" "$name" >"$SCRATCH/data/wayland-sessions/${file//[^a-z]/}.desktop"
  done
}

people() { # "account:uid:name"...
  stub nova-login "printf '%s\\n' $(printf '%q ' "$@")"
}

# <person>'s session has run with <theme>, and left its look.
look() { # person theme
  local theirs=$NOVA_LOGIN_STATE/people/$1
  mkdir -p "$theirs"
  # The engine takes no wallpaper through a link an app could have made.
  NOVA_PATH=$installed nova-theme set "$2" >"$SCRATCH/theme" 2>&1 || { cat "$SCRATCH/theme"; return 1; }
  NOVA_PATH=$installed nova-theme greeter-file colors.toml >"$theirs/colors.toml"
  NOVA_PATH=$installed nova-theme greeter-file shell.toml >"$theirs/shell.toml"
  cp "$XDG_STATE_HOME/nova/current/backdrop.ppm" "$theirs/"
}

hands() { HANDS=$* run timeout 60 "$greeter_session"; }

# What Hyprland was told, without what it was only asked.
told() { grep -v '^-j' "$SCRATCH/hyprctl"; }

@test "one person: the password is all it asks, a wrong one is said, and the right one starts Nova" {
  look ada tokyo-night
  hands shown still picture:one type:wrong picture:typed key:Return failed:Wrong_password still picture:refused \
    type:zebra7 key:Return
  [ "$status" -eq 0 ]
  [ "$(jq -rs 'map(.type) | join(" ")' "$REQUESTS")" = "create_session post_auth_message_response cancel_session create_session post_auth_message_response start_session" ]
  [ "$(jq -cs 'last | .cmd' "$REQUESTS")" = '["/usr/lib/nova/nova-greeter-run","wayland-sessions/nova"]' ]
  [ "$(jq -rs 'last | .env | join(" ")' "$REQUESTS")" = "XDG_SESSION_TYPE=wayland DESKTOP_SESSION=nova XDG_CURRENT_DESKTOP=Nova XDG_SESSION_DESKTOP=Nova" ]
  [ "$(cat "$NOVA_LOGIN_STATE/greeter/last")" = "ada	wayland-sessions/nova	0" ]
  # The pointer, which Hyprland keeps away until the login screen is there.
  [ "$(told)" = 'eval hl.config({ cursor = { invisible = false } })' ]
  # The password is nowhere but in what greetd was told.
  fails grep -rqs zebra7 "$SCRATCH/log" "$NOVA_LOGIN_STATE" "$XDG_RUNTIME_DIR"
  # Quiet, but for what this computer without a bus or Hyprland lacks.
  [ "$(grep -E '(WARN|ERROR).*(qml|scene|\.qml)|TypeError|ReferenceError' "$SCRATCH/log")" = "" ]
}

@test "several people and desktops: each in their own colours, the desktop chosen starts, and is remembered" {
  people 'ada:1000:Ada Lovelace' 'bob:1001:Bob' 'eve:1002:Evelyn Boyd Granville-Hopper'
  desktops Nova Plasma GNOME
  screen 2880x1800 1.5
  look ada catppuccin-latte
  look bob gruvbox
  echo '{"layout": "fr", "variant": "", "options": "caps:escape"}' >"$NOVA_LOGIN_STATE/people/bob/keyboard.json"
  printf 'eve\twayland-sessions/gnome\t0\nada\twayland-sessions/nova\t1\n' >"$NOVA_LOGIN_STATE/greeter/last"
  export NOVA_GREETER_LAYOUTS=us,de
  hands shown still chosen:Ada_Lovelace picture:several key:Right chosen:Bob still picture:several-next \
    key:Right chosen:Evelyn_Boyd_Granville-Hopper click:Ada_Lovelace chosen:Ada_Lovelace key:Right chosen:Bob key:Left \
    click:Nova still picture:several-desktops click:Plasma type:zebra7 still picture:several-typed key:Return
  [ "$status" -eq 0 ]
  [ "$(jq -rs 'last | .cmd[1]' "$REQUESTS")" = wayland-sessions/plasma ]
  [ "$(tail -n 1 "$NOVA_LOGIN_STATE/greeter/last")" = "ada	wayland-sessions/plasma	1" ]
  # Ada has the computer's layouts, and the one of them they used last; Bob their own.
  grep -A1 -Fx 'eval hl.config({ input = { kb_layout = "fr", kb_variant = "", kb_options = "caps:escape" } })' <(told) |
    grep -qx 'switchxkblayout all 0'
  [ "$(told | tail -n 2 | tr '\n' ' ')" = 'eval hl.config({ input = { kb_layout = "us,de", kb_variant = "", kb_options = "" } }) switchxkblayout all 1 ' ]
}

@test "without a password Return is enough, and an expired one is told from a wrong one" {
  people 'max:1000:Max' 'kid:1001:Kid'
  echo kid >"$NOVA_LOGIN_STATE/blank"
  hands shown type:zebra7 key:Return 'failed:Your_password_has_expired._Press_Ctrl+Alt+F2,_and_log_in_there_to_change_it.' still picture:expired \
    key:Right chosen:Kid still picture:no-password key:Return
  [ "$status" -eq 0 ]
  [ "$(jq -rs 'map(.username // empty) | join(" ")' "$REQUESTS")" = "max kid" ]
}

@test "on two displays, an upright one, and one of twice the pixels" {
  look ada rose-pine
  desktops Nova Plasma
  screen 1920x1080 1 1080x1920 1
  hands shown still picture:two-displays type:zebra7 key:Return
  [ "$status" -eq 0 ]
  screen 3840x2160 2
  hands shown still picture:twice-the-pixels type:zebra7 key:Return
  [ "$status" -eq 0 ]
}

@test "forty people on a small display, and a name that means no good" {
  many=()
  for n in {10..48}; do many+=("user$n:10$n:Person number $n"); done
  people 'ada:1000:<b>Ada</b> <img src="file:///etc/passwd"> $(reboot) %n {{x}}' "${many[@]}"
  desktops Nova Plasma GNOME Sway Niri COSMIC Xfce Budgie LXQt Cinnamon 'A desktop with a very long name of its own (Wayland)'
  printf 'ada\twayland-sessions/nova\t0\n' >"$NOVA_LOGIN_STATE/greeter/last"
  screen 1366x768 1
  hands shown still picture:forty key:Left chosen:Person_number_48 still picture:forty-last key:Right \
    click:Nova still picture:many-desktops key:Escape still type:zebra7 key:Return
  [ "$status" -eq 0 ]
  [ "$(jq -rs 'last | .cmd[1]' "$REQUESTS")" = wayland-sessions/nova ]
}

@test "a computer nobody has used Nova on yet, small" {
  screen 1366x768 1
  desktops Nova Plasma
  hands shown still picture:first type:zebra7 key:Return
  [ "$status" -eq 0 ]
}
