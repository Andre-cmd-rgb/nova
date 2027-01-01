#!/usr/bin/env bats

# What the login screen has to show (nova-greeter-list), and what each person's
# session leaves there for it (src/login/theme.d/greeter).

load ../test_helper

setup() {
  setup_scratch
  export NOVA_LOGIN_STATE=$SCRATCH/state NOVA_LOGIN_DATA=$SCRATCH/local:$SCRATCH/data NOVA_LOGIN_ICONS=$SCRATCH/icons NOVA_PATH=$SCRATCH/share
  wayland=$SCRATCH/data/wayland-sessions x11=$SCRATCH/data/xsessions
  mkdir -p "$SCRATCH/bin" "$wayland" "$x11" "$NOVA_LOGIN_STATE"/{people/ada,greeter} "$NOVA_PATH/themes/catppuccin" "$NOVA_LOGIN_ICONS"
  echo 'background = "#1e1e2e"' >"$NOVA_PATH/themes/catppuccin/colors.toml"
  PATH=$SCRATCH/bin:$PATH
  stub nova-login 'printf "ada:1000:Ada Lovelace\nbob:1001:bob\n"'
  entry "$wayland/nova.desktop" 'Name=Nova' 'DesktopNames=Nova;Hyprland;' 'Exec=/usr/lib/nova/bin/nova-session-start'
  entry "$wayland/plasma.desktop" 'Name=Plasma (Wayland)' 'DesktopNames=KDE' 'Exec=startplasma-wayland'
}

teardown() { teardown_scratch; }

stub() { # name body
  printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

entry() { # file line...
  local file=$1
  shift
  printf '%s\n' '[Desktop Entry]' "$@" >"$file"
}

list() { "$REPO_ROOT/src/login/nova-greeter-list" "$SCRATCH/looks"; }
ask() { list | jq -r "$1"; }

@test "the people, and the desktops with Nova first" {
  entry "$wayland/gnome.desktop" 'Name=GNOME' 'Name[it]=GNOME Italiano' 'Exec=gnome-session' '[Desktop Action new]' 'Name=Other'
  [ "$(ask '[.people[] | .id, .name] | join(" ")')" = "ada Ada Lovelace bob bob" ]
  [ "$(ask '[.desktops[].name] | join(",")')" = "Nova,GNOME,Plasma" ]
  [ "$(ask '.desktops[0].environment | join(" ")')" = "XDG_SESSION_TYPE=wayland DESKTOP_SESSION=nova XDG_CURRENT_DESKTOP=Nova:Hyprland XDG_SESSION_DESKTOP=Nova" ]
  [ "$(ask .last)" = ada ]
}

@test "a desktop that cannot start is not offered" {
  entry "$wayland/hidden.desktop" 'Name=Hidden' 'Exec=x' 'Hidden=true'
  entry "$wayland/nodisplay.desktop" 'Name=NoDisplay' 'Exec=x' 'NoDisplay=true'
  entry "$wayland/gone.desktop" 'Name=Gone' 'Exec=x' 'TryExec=not-installed-here'
  entry "$wayland/noexec.desktop" 'Name=Nothing'
  entry "$wayland/odd name;.desktop" 'Name=Odd' 'Exec=x'
  [ "$(ask '[.desktops[].name] | join(",")')" = "Nova,Plasma" ]
}

@test "a desktop's own file in /usr/local comes before the package's" {
  mkdir -p "$SCRATCH/local/wayland-sessions"
  entry "$SCRATCH/local/wayland-sessions/plasma.desktop" 'Name=My Plasma' 'Exec=x'
  [ "$(ask '[.desktops[].name] | join(",")')" = "Nova,My Plasma" ]
  entry "$SCRATCH/local/wayland-sessions/plasma.desktop" 'Name=My Plasma' 'Exec=x' 'Hidden=true'
  [ "$(ask '[.desktops[].name] | join(",")')" = Nova ]
}

@test "X11's desktops are there only with startx, told from Wayland's of the same name" {
  entry "$x11/plasmax11.desktop" 'Name=Plasma (X11)' 'Exec=startplasma-x11'
  # Somebody's computer may have startx in /usr/bin; then this has nothing to show.
  if ! command -v startx >/dev/null; then [ "$(ask '.desktops | length')" = 2 ]; fi
  stub startx :
  [ "$(ask '[.desktops[].name] | join(",")')" = "Nova,Plasma (Wayland),Plasma (X11)" ]
  [ "$(ask '.desktops[2].environment[0]')" = XDG_SESSION_TYPE=x11 ]
}

@test "each person's last desktop and layout, and who was last" {
  printf 'ada\twayland-sessions/plasma\t1\ngone\twayland-sessions/nova\t0\nbob\twayland-sessions/nova\t0\n' >"$NOVA_LOGIN_STATE/greeter/last"
  [ "$(ask '.people[0] | "\(.desktop) \(.layout)"')" = "wayland-sessions/plasma 1" ]
  [ "$(ask .last)" = bob ]
  # An account removed since was the last: the one before it.
  sed -i /^bob/d "$NOVA_LOGIN_STATE/greeter/last"
  [ "$(ask .last)" = ada ]
}

@test "a desktop that ended as soon as it started is told, one that ran is not" {
  touch "$NOVA_LOGIN_STATE/people/ada/started"
  [ "$(ask '[.people[].ended] | join(" ")')" = "true false" ]
  touch -d '1 minute ago' "$NOVA_LOGIN_STATE/people/ada/started"
  [ "$(ask '[.people[].ended] | join(" ")')" = "false false" ]
}

@test "who has no password is told from who has one" {
  echo bob >"$NOVA_LOGIN_STATE/blank"
  [ "$(ask '[.people[].blank] | join(" ")')" = "false true" ]
}

@test "the layouts a person types on, and nothing there that Hyprland would run" {
  theirs=$NOVA_LOGIN_STATE/people/ada/keyboard.json
  echo '{"layout": "us,de", "variant": ",nodeadkeys", "options": "grp:alt_shift_toggle", "more": 1}' >"$theirs"
  [ "$(ask '.people[] | .keyboard | tojson')" = '{"layout":"us,de","variant":",nodeadkeys","options":"grp:alt_shift_toggle"}
null' ]
  for wrong in '{"layout": "de\" }) os.execute(\"id", "variant": "", "options": ""}' '{"layout": "de", "variant": ["x"], "options": ""}' \
    '{"layout": "", "variant": "", "options": ""}' '{"layout": "de"}' '["de"]' 'de'; do
    echo "$wrong" >"$theirs"
    [ "$(ask '[.people[].keyboard] | tojson')" = '[null,null]' ]
  done
}

@test "a display as its person set it, and nothing that could leave the password no room" {
  theirs=$NOVA_LOGIN_STATE/people/ada/displays.json
  cat >"$theirs" <<'JSON'
{"eDP-1": {"mode": "3840x2400@60", "scale": 1.6, "transform": 0},
 "desc:Dell \"27\" \\ 1": {"mode": "2560x1440@143.97", "scale": 1, "transform": 1, "more": 1},
 "DP-1": {"mode": "1920x1080@60", "scale": 2, "transform": 0},
 "DP-2": {"mode": "1920x1080@60\" })", "scale": 1, "transform": 0},
 "DP-3": {"mode": "1920x1080@60", "scale": 0.01, "transform": 0},
 "DP-4": {"mode": "1920x1080@60", "scale": "auto", "transform": 0},
 "DP-5": {"mode": "1920x1080@60", "scale": 1, "transform": 9},
 "DP-6\nDP-7": {"mode": "1920x1080@60", "scale": 1, "transform": 0}}
JSON
  [ "$(ask '.people[] | .displays | tojson')" = '[{"output":"eDP-1","mode":"3840x2400@60","scale":1.6,"transform":0},{"output":"desc:Dell \"27\" \\ 1","mode":"2560x1440@143.97","scale":1,"transform":1}]
[]' ]
  for wrong in '["DP-1"]' '{"DP-1": 1}' 'DP-1'; do
    echo "$wrong" >"$theirs"
    [ "$(ask '[.people[].displays] | tojson')" = '[[],[]]' ]
  done
}

@test "a look is a copy of plain files, never of what a link names" {
  echo 'background = "#000000"' >"$NOVA_LOGIN_STATE/people/ada/colors.toml"
  echo secret >"$SCRATCH/secret"
  ln -s "$SCRATCH/secret" "$NOVA_LOGIN_STATE/people/ada/face"
  mkfifo "$NOVA_LOGIN_STATE/people/ada/backdrop.ppm"
  looked=$(list)
  [ "$(cat "$SCRATCH/looks/ada/colors.toml")" = 'background = "#000000"' ]
  [ ! -e "$SCRATCH/looks/ada/face" ]
  [ ! -e "$SCRATCH/looks/ada/backdrop.ppm" ]
  [ "$(jq -r '.people[0] | "\(.look) \(.face) \(.backdrop)"' <<<"$looked")" = "$SCRATCH/looks/ada  " ]
}

@test "what a person leaves is no more than a look: nothing huge, no size, no picture that is a program" {
  theirs=$NOVA_LOGIN_STATE/people/ada
  head -c 200000 /dev/zero >"$theirs/colors.toml"
  printf '%s\n' '[lock]' 'text = "#ffffff"' ' [font]' 'base-size = 900' $'\u00a0[spacing]' 'rows = 900' '[menu]' 'border = "#000000"' >"$theirs/shell.toml"
  echo '<svg xmlns="http://www.w3.org/2000/svg"/>' | tee "$theirs/backdrop.ppm" >"$theirs/face"
  cp "$theirs/face" "$NOVA_LOGIN_ICONS/bob"
  looked=$(list)
  # As somebody new to Nova, then.
  cmp "$SCRATCH/looks/ada/colors.toml" "$NOVA_PATH/themes/catppuccin/colors.toml"
  [ "$(jq -r '.people[0].backdrop' <<<"$looked")" = "$NOVA_PATH/greeter/backdrop.ppm" ]
  [ "$(jq -r '[.people[].face] | join("")' <<<"$looked")" = "" ]
  [ "$(cat "$SCRATCH/looks/ada/shell.toml")" = '[lock]
text = "#ffffff"
[menu]
border = "#000000"' ]
  head -c 2000000 /dev/zero | cat <(echo P6) - >"$theirs/backdrop.ppm"
  [ "$(ask '.people[0].backdrop')" = "$NOVA_PATH/greeter/backdrop.ppm" ]
}

@test "who has never used Nova has the theme it starts with, and its wallpaper as the lock shows it" {
  looked=$(list)
  [ "$(jq -r '.people[1].backdrop' <<<"$looked")" = "$NOVA_PATH/greeter/backdrop.ppm" ]
  cmp "$SCRATCH/looks/bob/colors.toml" "$NOVA_PATH/themes/catppuccin/colors.toml"
  [ -f "$REPO_ROOT/theme/palettes/catppuccin/colors.toml" ]
}

# As data/hypr/login.lua has it, so that nothing is to be seen of the change from one to the other.
@test "the colour their desktop begins on: their wallpaper's, their theme's, or the first theme's" {
  theirs=$NOVA_LOGIN_STATE/people/ada
  [ "$(ask '[.people[].ground] | join(" ")')" = '#1e1e2e #1e1e2e' ]
  echo 'background = "#2E3440"' >"$theirs/colors.toml"
  [ "$(ask '.people[0].ground')" = '#2E3440' ]
  printf 'P6\n# 0123456789abcdef\n# ground #183040\n1 1\n255\nrgb' >"$theirs/backdrop.ppm"
  [ "$(ask '.people[0].ground')" = '#183040' ]
  # Nothing but a colour, whatever a person leaves.
  printf 'P6\n# ground #18\e[31m\n1 1\n255\nrgb' >"$theirs/backdrop.ppm"
  echo 'background = "red"' >"$theirs/colors.toml"
  [ "$(ask '.people[0].ground')" = '#000000' ]
}

@test "the picture is the person's own, or else the one their other desktops use" {
  printf '\x89PNG theirs' >"$NOVA_LOGIN_ICONS/bob"
  printf 'GIF89a old' >"$NOVA_LOGIN_ICONS/ada"
  printf '\xff\xd8\xff mine' >"$NOVA_LOGIN_STATE/people/ada/face"
  [ "$(ask '.people[0].face')" = "$SCRATCH/looks/ada/face" ]
  [ "$(ask '.people[1].face')" = "$NOVA_LOGIN_ICONS/bob" ]
  rm -r "$NOVA_LOGIN_STATE/people/ada/face" "$SCRATCH/looks"
  [ "$(ask '.people[0].face')" = "$NOVA_LOGIN_ICONS/ada" ]
}

# One that is drawn from other files would hold up the login screen of all.
@test "what one account left as its picture or background is drawn only when it is one of pixels" {
  echo '<svg xmlns="http://www.w3.org/2000/svg"><image href="/dev/zero"/></svg>' |
    tee "$NOVA_LOGIN_ICONS/bob" "$NOVA_LOGIN_STATE"/people/ada/{face,backdrop.ppm,colors.toml} >/dev/null
  [ "$(ask '[.people[] | .face] | join("")')" = "" ]
  [ "$(ask '.people[0].backdrop')" = "" ]
  echo 'P6 1 1 255 rgb' >"$NOVA_LOGIN_STATE/people/ada/backdrop.ppm"
  [ "$(ask '.people[0].backdrop')" = "$SCRATCH/looks/ada/backdrop.ppm" ]
}

# ----------------------------------------------------- a session's side

look() {
  export HOME=$SCRATCH/home XDG_STATE_HOME=$SCRATCH/home/.local/state
  mkdir -p "$XDG_STATE_HOME/nova/current"
  "$REPO_ROOT/src/login/theme.d/greeter" "$XDG_STATE_HOME/nova/current/theme"
}

@test "a session leaves its colours, its blurred wallpaper and its picture, for the login screen alone to read" {
  theirs=$NOVA_LOGIN_STATE/people/$(id -un)
  mkdir -p "$theirs" "$SCRATCH/home/.local/state/nova/current"
  stub nova-theme 'echo "$*"'
  echo P6 >"$SCRATCH/home/.local/state/nova/current/backdrop.ppm"
  echo png >"$SCRATCH/home/.face"
  mkdir -p "$SCRATCH/home/.config/nova"
  echo '{"weather": "Rome", "bar": {"layout": {"left": ["nova.menu"], "center": [{"id": "nova.clock", "format": "h:mm AP", "zone": "Rome"}]}}}' \
    >"$SCRATCH/home/.config/nova/shell.json"
  look
  [ "$(cat "$theirs/colors.toml")" = 'greeter-file colors.toml' ]
  [ "$(cat "$theirs/shell.toml")" = 'greeter-file shell.toml' ]
  [ "$(cat "$theirs/backdrop.ppm")" = P6 ]
  [ "$(cat "$theirs/face")" = png ]
  # The clock's hours, and no word of the other settings.
  [ "$(jq -c '.bar.layout.center[0].format' "$theirs/clock.json")" = '"h:mm AP"' ]
  fails grep -q Rome "$theirs/clock.json"
  [ "$(stat -c %a "$theirs"/* | sort -u)" = 640 ]
  # A wallpaper or a picture that has gone is gone there too, as is one a link names.
  rm "$SCRATCH/home/.local/state/nova/current/backdrop.ppm" "$SCRATCH/home/.face" "$SCRATCH/home/.config/nova/shell.json"
  echo secret >"$SCRATCH/secret"
  ln -s "$SCRATCH/secret" "$SCRATCH/home/.face"
  look
  [ "$(ls -A "$theirs" | xargs)" = 'colors.toml shell.toml' ]
}

@test "a session leaves the layouts it types on, and another desktop's leaves them as they are" {
  theirs=$NOVA_LOGIN_STATE/people/$(id -un)
  mkdir -p "$theirs"
  stub nova-theme 'echo "$*"'
  stub hyprctl '[[ "$1 $2" == "-j --batch" ]] || exit 1
printf "{\"option\": \"input:kb_%s\", \"str\": \"%s\", \"set\": true}\n\n\n" layout us,de variant ,nodeadkeys options caps:escape'
  look
  [ "$(cat "$theirs/keyboard.json")" = '{"layout":"us,de","variant":",nodeadkeys","options":"caps:escape"}' ]
  stub hyprctl 'echo "HYPRLAND_INSTANCE_SIGNATURE not set!"; exit 1'
  look
  [ "$(jq -r .layout "$theirs/keyboard.json")" = us,de ]
}

@test "a session leaves what was chosen for its displays in Settings" {
  theirs=$NOVA_LOGIN_STATE/people/$(id -un)
  mkdir -p "$theirs" "$SCRATCH/home/.local/state/nova"
  stub nova-theme 'echo "$*"'
  echo '{"eDP-1": {"name": "eDP-1", "mode": "1920x1200@60", "scale": 1, "transform": 0, "disabled": false, "main": true}}' \
    >"$SCRATCH/home/.local/state/nova/monitors.json"
  look
  [ "$(cat "$theirs/displays.json")" = '{"eDP-1":{"mode":"1920x1200@60","scale":1,"transform":0}}' ]
}

@test "without Nova's login screen a session leaves nothing" {
  stub nova-theme 'echo "$*"'
  look
  [ "$(ls "$NOVA_LOGIN_STATE/people")" = ada ]
}
