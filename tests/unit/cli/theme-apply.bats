#!/usr/bin/env bats

# nova-theme-apply, which runs each app's script with the theme's folder, and
# Hyprland's own, which takes the borders.

load ../test_helper

setup() {
  setup_scratch
  export CALLS="$SCRATCH/calls" HOME="$SCRATCH/home" XDG_STATE_HOME="$SCRATCH/state" XDG_CONFIG_HOME="$SCRATCH/config"
  export NOVA_THEME_D="$SCRATCH/theme.d"
  theme=$XDG_STATE_HOME/nova/current/theme
  apply=$REPO_ROOT/src/cli/bin/nova-theme-apply
  write_file "$theme/colors.toml" 'background = "#ffffff"'
  mkdir -p "$SCRATCH/bin" "$HOME" "$NOVA_THEME_D"
  : >"$CALLS"
  stub logger
  stub hyprctl
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() { teardown_scratch; }

stub() { # name [body]: logs "name args" to $CALLS, then runs body
  printf '#!/bin/bash\necho "%s $*" >>"$CALLS"\n%s\n' "$1" "${2:-exit 0}" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

app() { # name body
  printf '#!/bin/bash\n%s\n' "$2" >"$NOVA_THEME_D/$1"
  chmod +x "$NOVA_THEME_D/$1"
}

@test "every app's script gets the theme's folder" {
  app one 'echo "one $1" >>"$CALLS"'
  app two 'echo "two $1" >>"$CALLS"'
  echo not a script >"$NOVA_THEME_D/notes"
  run "$apply"
  [ "$status" -eq 0 ]
  [ "$(sort "$CALLS")" = "one $theme
two $theme" ]
}

@test "only the apps named are told, and one that is not there is an error" {
  app one 'echo one >>"$CALLS"'
  app two 'echo two >>"$CALLS"'
  run "$apply" two
  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = two ]
  run "$apply" three
  [ "$status" -eq 2 ]
  run "$apply" ../bin/logger
  [ "$status" -eq 2 ]
}

@test "the scripts run side by side" {
  # Each waits for the other.
  app one 'touch "$SCRATCH/one"; for _ in {1..40}; do [[ -e $SCRATCH/two ]] && exit; sleep 0.05; done; exit 1'
  app two 'touch "$SCRATCH/two"; for _ in {1..40}; do [[ -e $SCRATCH/one ]] && exit; sleep 0.05; done; exit 1'
  run "$apply"
  [ "$status" -eq 0 ]
  [ ! -s "$CALLS" ]
}

@test "a script that fails is logged with what it said, and the theme is set all the same" {
  app good 'echo good >>"$CALLS"'
  app bad 'echo "no such palette" >&2; exit 3'
  run "$apply"
  [ "$status" -eq 0 ]
  grep -qx good "$CALLS"
  grep -q '^logger .*bad did not take the theme (3): no such palette' "$CALLS"
}

@test "a script that hangs is ended, and one gone to the background is not waited for" {
  app hangs 'sleep 60'
  app slow '(sleep 30; echo late >>"$CALLS") &'
  sed 's/^limit=5$/limit=0.3/' "$apply" >"$SCRATCH/apply"
  grep -qx 'limit=0.3' "$SCRATCH/apply"
  SECONDS=0
  run bash "$SCRATCH/apply"
  [ "$status" -eq 0 ]
  ((SECONDS < 10))
  grep -q '^logger .*hangs did not take the theme (124)' "$CALLS"
  pkill -f '^sleep 30$' || true
}

@test "of two changes at once, the second's scripts run after the first's" {
  app slow 'echo "in $(<"$1/colors.toml")" >>"$CALLS"; sleep 0.3; echo out >>"$CALLS"'
  "$apply" & first=$!
  sleep 0.1
  echo second >"$theme/colors.toml"
  "$apply"
  wait "$first"
  [ "$(cat "$CALLS")" = 'in background = "#ffffff"
out
in second
out' ]
}

@test "without a theme there is nothing to hand on" {
  rm "$theme/colors.toml"
  run "$apply"
  [ "$status" -eq 1 ]
  [[ $output == *"no theme is set yet"* ]]
}

@test "Hyprland takes the theme's borders without reading its whole config again" {
  hyprland=$REPO_ROOT/theme/apps/nova/hyprland
  run "$hyprland" "$theme"
  [ "$status" -eq 0 ]
  [ ! -s "$CALLS" ]
  export HYPRLAND_INSTANCE_SIGNATURE=test
  write_file "$XDG_CONFIG_HOME/nova/hypr/looknfeel.lua" '-- general = { border_size = 2 }'
  "$hyprland" "$theme"
  [ "$(cat "$CALLS")" = "hyprctl eval dofile(\"$theme/hyprland.lua\")" ]
  # Someone's own borders stay on top of the theme's.
  : >"$CALLS"
  write_file "$XDG_CONFIG_HOME/nova/hypr/looknfeel.lua" 'hl.config({ general = { border_size = 2 } })'
  "$hyprland" "$theme"
  [ "$(cat "$CALLS")" = 'hyprctl reload' ]
}

# ---- Nova's own scripts, as they are installed side by side -------------------

# A home with every app they know in it, and each script counted as it starts.
every_app() {
  # shellcheck source=tests/unit/theme/apps-windows/setup.bash
  source "$REPO_ROOT/tests/unit/theme/apps-windows/setup.bash"
  local app file
  look_home
  unset T3CODE_HOME CLAUDE_CONFIG_DIR
  export XDG_CURRENT_DESKTOP=Nova:Hyprland HYPRLAND_INSTANCE_SIGNATURE=test DCONF_PROFILE=/nova/
  for app in foot alacritty kitty ghostty konsole btop busctl hyprctl nova-hyprland-x11-scale; do
    printf '#!/bin/sh\n' >"$SCRATCH/bin/$app"
  done
  printf '#!/bin/sh\n[ "$1" != load ] || cat >"$HOME/dconf"\n' >"$SCRATCH/bin/dconf"
  printf '#!/bin/sh\nexit 1\n' >"$SCRATCH/bin/nova-session-pgrep"
  chmod +x "$SCRATCH"/bin/*
  parts=()
  for file in "$REPO_ROOT"/theme/apps/*/*; do
    [[ ${file##*/} != *.* ]] || continue
    parts+=("${file##*/}")
    app "${file##*/}" "echo ${file##*/} >>\"\$CALLS\"; exec '$file' \"\$@\""
  done
  ((${#parts[@]} > 5))
}

new_home() {
  rm -rf -- "${HOME:?}"
  mkdir -p "$HOME/.vscode/extensions" "$HOME/.claude" "$HOME/.t3/userdata" "$HOME/.mozilla/firefox/a.default" \
    "$XDG_CONFIG_HOME/zed" "$XDG_CONFIG_HOME/alacritty" "$look"
  echo '[]' >"$HOME/.vscode/extensions/extensions.json"
  echo '{}' >"$HOME/.mozilla/firefox/a.default/times.json"
  echo '[window]' >"$XDG_CONFIG_HOME/alacritty/alacritty.toml"
  render tokyo-night
  : >"$CALLS"
}

# What they left in the home, in no order of theirs, and no time of day.
left() {
  find "$HOME" \( -type f -o -type l \) ! -path "$theme/*" ! -name '.*lock' | sort | while IFS= read -r file; do
    echo "== ${file#"$HOME/"}"
    case $file in
      */share/icons/*) ;;
      *) if [[ -L $file ]]; then readlink "$file"; else sed -E 's/"[0-9]{4}-[0-9T:.-]+Z"/now/g' "$file" | sort; fi ;;
    esac
  done
}

@test "Nova's own scripts run once a change, side by side, and leave what each leaves alone" {
  every_app
  new_home
  local from took=''
  for part in "${parts[@]}"; do
    from=${EPOCHREALTIME/[^0-9]/}
    "$NOVA_THEME_D/$part" "$theme"
    took+="$part $(((${EPOCHREALTIME/[^0-9]/} - from) / 1000)), "
  done
  left >"$SCRATCH/alone"
  for file in .vscode/extensions/nova.nova-theme-1.0.0/theme.json .claude/themes/nova.json .t3/userdata/themes/nova.json \
    .mozilla/firefox/a.default/user.js .config/zed/themes/nova.json .config/gtk-4.0/gtk.css .local/state/nova/look/etc/kdeglobals dconf; do
    grep -qxF "== $file" "$SCRATCH/alone" || { echo "no $file"; false; }
  done
  new_home
  from=${EPOCHREALTIME/[^0-9]/}
  "$apply"
  echo "# ms: ${took}all side by side $(((${EPOCHREALTIME/[^0-9]/} - from) / 1000))" >&3
  [ "$(sort "$CALLS")" = "$(printf '%s\n' "${parts[@]}" | sort)" ]
  left | diff "$SCRATCH/alone" -
}

@test "one of Nova's own scripts that hangs or breaks keeps the theme from no other app" {
  every_app
  export NOVA_ICONS=$SCRATCH/none # made afresh in each new home, they take a moment
  for part in "${parts[@]}"; do
    new_home
    cp "$NOVA_THEME_D/$part" "$SCRATCH/whole"
    app "$part" 'echo broken; exit 3'
    "$apply"
    [ "$(grep -c '^logger ' "$CALLS")" = 1 ]
    grep -q "^logger .*$part did not take the theme (3)" "$CALLS"
    [ "$(grep -vc '^logger ' "$CALLS")" = $((${#parts[@]} - 1)) ]
    cp "$SCRATCH/whole" "$NOVA_THEME_D/$part"
  done
}
