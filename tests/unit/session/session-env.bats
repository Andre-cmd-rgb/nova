#!/usr/bin/env bats

# The environment of a Nova session, data/session/uwsm/env-nova: as sh leaves
# it, as uwsm's own prepare-env.sh gathers it, and for Nova alone. nova-launch,
# which reads the account's language (src/session/launch), is a stand-in that
# prints what the real one does.

load ../test_helper

setup() {
  setup_scratch
  export HOME=$SCRATCH/home
  bin=$SCRATCH/lib/bin
  mkdir -p "$HOME" "$bin" "$SCRATCH/bin" "$SCRATCH/share/uwsm" "$SCRATCH/menus"
  printf '#!/bin/sh\n[ "$*" = --locale ] && cat "%s/locale" 2>/dev/null\nexit 0\n' "$SCRATCH" >"$bin/nova-launch"
  # uwsm asks systemd whether xdg-user-dirs runs; it does, so uwsm runs no
  # xdg-user-dirs-update of its own.
  printf '#!/bin/sh\nexit 0\n' >"$SCRATCH/bin/systemctl"
  chmod +x "$bin/nova-launch" "$SCRATCH/bin/systemctl"
  env_nova=$SCRATCH/share/uwsm/env-nova
  sed "s|/usr/lib/nova/bin|$bin|g; s|/etc/xdg/menus|$SCRATCH/menus|g; s|/usr/share/wayland-sessions|$SCRATCH/sessions|g; s|/usr/share/nova/apps.env|$SCRATCH/apps.env|g" "$REPO_ROOT/data/session/uwsm/env-nova" >"$env_nova"
}

teardown() { teardown_scratch; }

# env-nova sourced by sh with IFS=<ifs> ("default": as sh starts): the
# environment it leaves, sorted. Fails where sh does not get past it.
sourced() { # ifs [name=value...]
  local ifs=$1
  shift
  env -i HOME="$HOME" PATH=/usr/bin LANG=en_US.UTF-8 XDG_MENU_PREFIX=nova- GTK_USE_PORTAL=1 "$@" \
    sh -euc '[ "$1" = default ] || IFS=$1; . "$2"; echo past >&2; env' _ "$ifs" "$env_nova" \
    >"$SCRATCH/env" 2>"$SCRATCH/err" || { cat "$SCRATCH/err"; return 1; }
  grep -qx past "$SCRATCH/err" || { cat "$SCRATCH/err"; return 1; }
  grep -v '^_=' "$SCRATCH/env" | LC_ALL=C sort
}

@test "it runs to its end with IFS=':', as uwsm sources it, and leaves what it leaves with the default IFS" {
  printf 'export LANG=it_IT.UTF-8\nexport LANGUAGE=it:en\nexport LC_TIME=en_GB.UTF-8\nunset LC_PAPER\n' >"$SCRATCH/locale"
  sourced default LC_PAPER=de_DE.UTF-8 >"$SCRATCH/default"
  sourced : LC_PAPER=de_DE.UTF-8 >"$SCRATCH/colon"
  diff "$SCRATCH/default" "$SCRATCH/colon"
  grep -qx LANG=it_IT.UTF-8 "$SCRATCH/colon"
  grep -qx LANGUAGE=it:en "$SCRATCH/colon"
  grep -qx LC_TIME=en_GB.UTF-8 "$SCRATCH/colon"
  fails grep -q '^LC_PAPER=' "$SCRATCH/colon"
}

@test "an account with no language of its own keeps the computer's, and a nova-launch that fails costs no login" {
  sourced : >"$SCRATCH/out"
  grep -qx LANG=en_US.UTF-8 "$SCRATCH/out"
  printf '#!/bin/sh\nexit 1\n' >"$bin/nova-launch"
  sourced : >"$SCRATCH/out"
  grep -qx LANG=en_US.UTF-8 "$SCRATCH/out"
}

@test "Nova's commands come first on the PATH, once" {
  sourced : >"$SCRATCH/out"
  grep -qx "PATH=$bin:/usr/bin" "$SCRATCH/out"
  sourced : PATH="$bin:/usr/bin" >"$SCRATCH/out"
  grep -qx "PATH=$bin:/usr/bin" "$SCRATCH/out"
}

# GTK in the shell would wait on the portal, which waits on the shell.
@test "GTK_USE_PORTAL is left to nova-launch" {
  sourced : >"$SCRATCH/out"
  fails grep -q '^GTK_USE_PORTAL=' "$SCRATCH/out"
}

@test "KDE's apps find their menu where Plasma is installed, and the usual one elsewhere" {
  sourced : >"$SCRATCH/out"
  fails grep -q '^XDG_MENU_PREFIX=' "$SCRATCH/out"
  : >"$SCRATCH/menus/plasma-applications.menu"
  sourced : >"$SCRATCH/out"
  grep -qx XDG_MENU_PREFIX=plasma- "$SCRATCH/out"
}

@test "Chromium's and Electron's apps are found first where they keep Plasma's sign-ins, on a computer with Plasma" {
  sourced : XDG_RUNTIME_DIR=/run/user/7 >"$SCRATCH/out"
  fails grep -q sign-ins "$SCRATCH/out"
  write_file "$SCRATCH/sessions/plasma.desktop" ''
  sourced : XDG_RUNTIME_DIR=/run/user/7 >"$SCRATCH/out"
  grep -qx "PATH=/run/user/7/nova/sign-ins/bin:$bin:/usr/bin" "$SCRATCH/out"
  grep -q "^XDG_DATA_DIRS=/run/user/7/nova/sign-ins/share:.*:/usr/share$" "$SCRATCH/out"
}

@test "other people's apps take Nova's look, and a look that is not there costs no login" {
  sourced : >"$SCRATCH/out"
  printf 'export DCONF_PROFILE=/nova\n' >"$SCRATCH/apps.env"
  sourced : >"$SCRATCH/out"
  grep -qx DCONF_PROFILE=/nova "$SCRATCH/out"
}

# uwsm's preloader for a session of these desktops, with Nova's file in the
# data folders: the environment it hands on, a line a variable.
prepared() { # desktop-names
  local prepare=/usr/lib/uwsm/prepare-env.sh vars=$SCRATCH/vars first=${1%%:*}
  # The variables as uwsm writes them for it (main.py's aux_vars).
  printf '%s\n' __SELF_NAME__=uwsm __WM_ID__=Hyprland __WM_ID_UNIT_STRING__=Hyprland __WM_BIN_ID__=hyprland \
    "__WM_DESKTOP_NAMES__=$1" "__WM_FIRST_DESKTOP_NAME__=$first" __WM_DESKTOP_NAMES_EXCLUSIVE__=true \
    __LOAD_PROFILE__=false $'__OIFS__=" \t\n"' __RANDOM_MARK__=nova0mark IN_UWSM_ENV_PRELOADER=true >"$vars"
  env -i HOME="$HOME" PATH="$SCRATCH/bin:/usr/bin" LANG=en_US.UTF-8 XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" \
    XDG_CONFIG_DIRS="$SCRATCH/none" XDG_DATA_DIRS="$SCRATCH/share" \
    sh "$prepare" "$vars" /usr/share/uwsm/plugins/hyprland.sh >"$SCRATCH/out" 2>"$SCRATCH/err" || { cat "$SCRATCH/err"; return 1; }
  grep -aq nova0mark "$SCRATCH/out" || { cat "$SCRATCH/out" "$SCRATCH/err"; return 1; }
  sed -z '1s/^.*nova0mark//' "$SCRATCH/out" | tr '\0' '\n'
}

@test "uwsm's own preloader reads it to its mark, for Nova and for no other desktop" {
  [[ -f /usr/lib/uwsm/prepare-env.sh ]] || needs "uwsm's prepare-env.sh"
  prepared Nova:Hyprland >"$SCRATCH/env"
  grep -qx XDG_CURRENT_DESKTOP=Nova:Hyprland "$SCRATCH/env"
  grep -qx NOVA_PATH=/usr/share/nova "$SCRATCH/env"
  grep -qx "PATH=$bin:$SCRATCH/bin:/usr/bin" "$SCRATCH/env"
  prepared Hyprland >"$SCRATCH/env"
  grep -qx XDG_CURRENT_DESKTOP=Hyprland "$SCRATCH/env"
  fails grep -q nova-launch "$SCRATCH/env"
  fails grep -qE '^(NOVA_PATH|GNOME_DESKTOP_SESSION_ID)=' "$SCRATCH/env"
}
