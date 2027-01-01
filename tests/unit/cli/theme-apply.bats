#!/usr/bin/env bats

# nova-theme-apply, which runs each app's script with the theme's folder, and
# the two scripts of Nova's own: Hyprland's borders and the login screen's copy.

load ../test_helper

setup() {
  setup_scratch
  export CALLS="$SCRATCH/calls" HOME="$SCRATCH/home" XDG_STATE_HOME="$SCRATCH/state" XDG_CONFIG_HOME="$SCRATCH/config"
  export NOVA_THEME_D="$SCRATCH/theme.d" NOVA_GREETER_DIR="$SCRATCH/greeter"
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

@test "the login screen gets its own copy, readable by all, and nothing of the picture" {
  greeter=$REPO_ROOT/theme/apps/nova/greeter
  stub getent "echo \"me:x:1:1::$HOME:/bin/sh\""
  write_file "$theme/shell.toml" '[lock]'
  write_file "$theme/chromium.theme" '1,2,3'
  write_file "$theme/../backdrop.ppm" 'P6'
  write_file "$theme/../background" 'the photo'
  chmod 600 "$theme"/* "$theme"/../backdrop.ppm
  # None where the login screen is not Nova's.
  "$greeter" "$theme"
  [ ! -e "$NOVA_GREETER_DIR" ]
  mkdir "$NOVA_GREETER_DIR"
  "$greeter" "$theme"
  [ "$(cd "$NOVA_GREETER_DIR" && stat -c '%n %a' *)" = 'backdrop.ppm 644
chromium.theme 644
colors.toml 644
shell.toml 644' ]
  # A background gone takes its copy with it.
  rm "$theme/../backdrop.ppm"
  "$greeter" "$theme"
  [ ! -e "$NOVA_GREETER_DIR/backdrop.ppm" ]
}

@test "a session in a home of its own leaves the login screen alone" {
  stub getent 'echo "me:x:1:1::/home/somebody:/bin/sh"'
  mkdir "$NOVA_GREETER_DIR"
  "$REPO_ROOT/theme/apps/nova/greeter" "$theme"
  [ -z "$(ls "$NOVA_GREETER_DIR")" ]
}
