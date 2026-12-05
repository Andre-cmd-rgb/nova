#!/usr/bin/env bats

# nova bar: the bar's see-through look, written to shell.json and read back as the menu reads them, and the widgets placed by asking the
# shell, a stub that writes down each call and answers $ANSWER.

load ../test_helper

setup() {
  setup_scratch
  export HOME="$SCRATCH/home" NOVA_PATH="$SCRATCH/nova" CALLS="$SCRATCH/calls" ANSWER=ok
  mkdir -p "$HOME/.config/nova" "$NOVA_PATH/default" "$SCRATCH/bin"
  cp "$REPO_ROOT/data/defaults/shell.json" "$NOVA_PATH/default/shell.json"
  cat >"$SCRATCH/bin/nova-shell" <<'STUB'
#!/bin/bash
echo "$*" >>"$CALLS"
[[ $1 == -q ]] && exit 0
if [[ $ANSWER == absent ]]; then echo "nova-shell: the shell is not running" >&2; exit 1; fi
echo "$ANSWER"
STUB
  printf '#!/bin/bash\n' >"$SCRATCH/bin/sleep"
  chmod +x "$SCRATCH/bin/nova-shell" "$SCRATCH/bin/sleep"
  export PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:$PATH"
}

teardown() { teardown_scratch; }

settings() { jq -cS "$1" "$HOME/.config/nova/shell.json"; }

@test "the bar is always at the top: no verb moves it, and a change drops an edge an older file names" {
  run nova-bar position bottom
  [ "$status" -eq 2 ]
  echo '{"version":1,"bar":{"position":"left","transparent":false}}' >"$HOME/.config/nova/shell.json"
  nova-bar transparent true
  [ "$(settings '.bar | has("position")')" = false ]
  [ "$(settings '[.version, .bar.transparent]')" = '[1,true]' ]
  grep -qx -- '-q shell reloadConfig' "$CALLS"
}

@test "see-through: on by default, toggled, set, and the result said" {
  [ "$(nova-bar transparent)" = on ]
  [ "$(nova-bar transparent toggle)" = 'The bar is solid.' ]
  [ "$(nova-bar transparent)" = off ]
  [ "$(nova-bar transparent true)" = 'The bar is see-through.' ]
  [ "$(nova-bar transparent)" = on ]
  run nova-bar transparent maybe
  [ "$status" -eq 1 ]
}

@test "the menu reads what the shell draws from, though the user's settings are not usable" {
  for broken in '[]' 'not json' '{"bar":{"transparent":false}}' '{"version":1,"bar":7}'; do
    echo "$broken" >"$HOME/.config/nova/shell.json"
    [ "$(nova-bar transparent)" = on ]
  done
  echo '{"version":1,"bar":{"transparent":false}}' >"$HOME/.config/nova/shell.json"
  [ "$(nova-bar transparent)" = off ]
}

@test "settings that cannot be read are never written over, and an empty file is" {
  for broken in 'not json' '{"version":1,"idle":{"lock":600},}' '{"bar":{"transparent":true}}'; do
    echo "$broken" >"$HOME/.config/nova/shell.json"
    run nova-bar transparent true
    [ "$status" -eq 1 ]
    [[ $output == *"is not a config Nova can read"* ]]
    [ "$(<"$HOME/.config/nova/shell.json")" = "$broken" ]
  done
  [ ! -e "$CALLS" ]
  printf '\n' >"$HOME/.config/nova/shell.json"
  nova-bar transparent true
  [ "$(nova-bar transparent)" = on ]
}

@test "with no NOVA_PATH, Nova's settings are read from /usr/share/nova" {
  run env -u NOVA_PATH bash -c 'source "$1"; echo "$DEFAULTS_FILE"' _ "$REPO_ROOT/src/cli/bin/nova-shell-config"
  [ "$status" -eq 0 ]
  [ "$output" = /usr/share/nova/default/shell.json ]
}

@test "settings without a bar have Nova's, and a change keeps its widgets" {
  echo '{"version":1,"idle":{"lock":600}}' >"$HOME/.config/nova/shell.json"
  nova-bar transparent true
  [ "$(settings '[.bar.transparent, .idle.lock]')" = '[true,600]' ]
  [ "$(settings .bar.layout)" = "$(jq -cS .bar.layout "$NOVA_PATH/default/shell.json")" ]
}

@test "defaults puts back the bar Nova ships, and the rest of the settings stay" {
  echo '{"version":1,"idle":{"lock":60},"bar":{"transparent":true}}' >"$HOME/.config/nova/shell.json"
  nova-bar defaults
  [ "$(settings .bar)" = "$(jq -cS .bar "$NOVA_PATH/default/shell.json")" ]
  [ "$(settings .idle.lock)" = 60 ]
}

@test "defaults and edits keep Screen Time recording on an un-migrated shell.json, matching Layout.js" {
  # Before 1.0.0-rc.15 Screen Time was named in bar.layout for both recording
  # and its widget; defaults replaces .bar, so the migration must move it to
  # plugins first.
  cat >"$HOME/.config/nova/shell.json" <<'JSON'
{"version":1,"bar":{"layout":{"left":[],"center":[],"right":[{"id":"nova.tray"},{"id":"nova.screentime","showTotal":false,"indicator":true},{"id":"nova.network"}]}},"plugins":[]}
JSON
  nova-bar transparent true
  # With the privacy indicator, which Nova's bar gained since (ADDED, below).
  [ "$(settings .bar.layout.right)" = '[{"id":"nova.privacy"},{"id":"nova.tray"},{"id":"nova.screentime-today","off":true,"showTotal":false},{"id":"nova.network"}]' ]
  [ "$(settings .plugins)" = '[{"id":"nova.screentime"}]' ]

  # Resetting the bar on an un-migrated file still keeps Screen Time recording.
  cat >"$HOME/.config/nova/shell.json" <<'JSON'
{"version":1,"bar":{"layout":{"left":[],"center":[],"right":[{"id":"nova.tray"},{"id":"nova.screentime","indicator":true}]}},"plugins":[]}
JSON
  nova-bar defaults
  [ "$(settings .bar)" = "$(jq -cS .bar "$NOVA_PATH/default/shell.json")" ]
  [ "$(settings .plugins)" = '[{"id":"nova.screentime"}]' ]

  # One switched off stays off.
  echo '{"version":1,"bar":{"layout":{"right":[{"id":"nova.screentime","off":true}]}}}' >"$HOME/.config/nova/shell.json"
  nova-bar defaults
  [ "$(settings .plugins)" = '[]' ]

  # One beside the widget already keeps the widget once and Screen Time once.
  echo '{"version":1,"bar":{"layout":{"right":[{"id":"nova.screentime"},{"id":"nova.screentime-today"}]}},"plugins":[{"id":"nova.screentime"}]}' >"$HOME/.config/nova/shell.json"
  nova-bar transparent true
  [ "$(settings '[.bar.layout.right, .plugins]')" = '[[{"id":"nova.screentime-today"},{"id":"nova.privacy"}],[{"id":"nova.screentime"}]]' ]

  # A bare-string entry is on too.
  echo '{"version":1,"bar":{"layout":{"right":["nova.screentime"]}}}' >"$HOME/.config/nova/shell.json"
  nova-bar defaults
  [ "$(settings .plugins)" = '[{"id":"nova.screentime"}]' ]
  echo '{"version":1,"bar":{"layout":{"right":["nova.screentime"]}}}' >"$HOME/.config/nova/shell.json"
  nova-bar transparent true
  [ "$(settings '[.bar.layout.right, .plugins]')" = '[[{"id":"nova.screentime-today","off":true},{"id":"nova.privacy"}],[{"id":"nova.screentime"}]]' ]

  # These are the cases tests/qml/shell-json-test.qml takes Layout.upgraded
  # through, with the same ends: the two rules are held to one behaviour.
  # Not one file of cases both read: the QML runner runs each test from a
  # folder of its own, with the installed shell and not the repository.

  # The shell's Layout.js and the CLI's nova-shell-config carry the exact same
  # split-plugin map.
  local js_split cli_split
  js_split=$(sed -n 's/^var SPLIT = //p' "$REPO_ROOT/src/shell/services/Layout.js" | jq -cS .)
  cli_split=$(sed -n "s/^SHELL_CONFIG_SPLIT='\(.*\)'/\1/p" "$REPO_ROOT/src/cli/bin/nova-shell-config" | jq -cS .)
  [ -n "$js_split" ]
  [ "$js_split" = "$cli_split" ]
}

@test "a plugin Nova no longer has is dropped from an older shell.json as it is read, and gone at the next save, matching Layout.js" {
  # AirDrop left Nova in 1.0.0-rc.15: its id in the bar, in plugins (an
  # object or the bare id) and in disabledPlugins.
  cat >"$HOME/.config/nova/shell.json" <<'JSON'
{"version":1,"bar":{"layout":{"left":["nova.airdrop"],"center":[],"right":[{"id":"nova.tray"},{"id":"nova.airdrop","off":true}]}},"plugins":[{"id":"nova.airdrop"},"nova.airdrop",{"id":"nova.screentime"}],"disabledPlugins":["nova.airdrop","nova.weather"]}
JSON
  local read
  read=$(bash -c 'source "$1"; in_effect' _ "$REPO_ROOT/src/cli/bin/nova-shell-config")
  [ "$(jq -cS '[.bar.layout, .plugins, .disabledPlugins]' <<<"$read")" = '[{"center":[],"left":[],"right":[{"id":"nova.privacy"},{"id":"nova.tray"}]},[{"id":"nova.screentime"}],["nova.weather"]]' ]
  grep -qF nova.airdrop "$HOME/.config/nova/shell.json"
  nova-bar transparent true
  [ "$(settings '[.bar.layout.left, .bar.layout.right, .plugins, .disabledPlugins, .bar.transparent]')" = '[[],[{"id":"nova.privacy"},{"id":"nova.tray"}],[{"id":"nova.screentime"}],["nova.weather"],true]' ]
  fails grep -qF nova.airdrop "$HOME/.config/nova/shell.json"

  # The list of plugins switched off goes with its last name.
  echo '{"version":1,"disabledPlugins":["nova.airdrop"]}' >"$HOME/.config/nova/shell.json"
  nova-bar transparent true
  [ "$(settings 'has("disabledPlugins")')" = false ]

  # A config that never named it is read as it is.
  echo '{"version":1,"bar":{"layout":{"right":[{"id":"nova.privacy"},{"id":"nova.tray"}]}},"plugins":[]}' >"$HOME/.config/nova/shell.json"
  read=$(bash -c 'source "$1"; in_effect' _ "$REPO_ROOT/src/cli/bin/nova-shell-config")
  [ "$(jq -cS '[.bar.layout, .plugins, has("disabledPlugins")]' <<<"$read")" = '[{"right":[{"id":"nova.privacy"},{"id":"nova.tray"}]},[],false]' ]

  # These are the cases tests/qml/shell-json-test.qml takes Layout.upgraded
  # through, with the same ends; and the two carry the same list.
  local js_retired cli_retired
  js_retired=$(sed -n 's/^var RETIRED = //p' "$REPO_ROOT/src/shell/services/Layout.js" | jq -cS .)
  cli_retired=$(sed -n "s/^SHELL_CONFIG_RETIRED='\(.*\)'/\1/p" "$REPO_ROOT/src/cli/bin/nova-shell-config" | jq -cS .)
  [ -n "$js_retired" ]
  [ "$js_retired" = "$cli_retired" ]
}

@test "an idle time Nova no longer has is dropped from an older shell.json as it is read, and gone at the next save, matching Layout.js" {
  # The screensaver's wait left Nova after 1.0.0-rc.17.
  echo '{"version":1,"idle":{"screensaver":180,"lock":600}}' >"$HOME/.config/nova/shell.json"
  local read
  read=$(bash -c 'source "$1"; in_effect' _ "$REPO_ROOT/src/cli/bin/nova-shell-config")
  [ "$(jq -c .idle <<<"$read")" = '{"lock":600}' ]
  grep -qF '"screensaver"' "$HOME/.config/nova/shell.json"
  nova-bar transparent true
  [ "$(settings .idle)" = '{"lock":600}' ]
  # An idle that is no object is left as it is.
  echo '{"version":1,"idle":"soon"}' >"$HOME/.config/nova/shell.json"
  read=$(bash -c 'source "$1"; in_effect' _ "$REPO_ROOT/src/cli/bin/nova-shell-config")
  [ "$(jq -c .idle <<<"$read")" = '"soon"' ]
  # The cases tests/qml/shell-json-test.qml takes Layout.upgraded through;
  # and the two carry the same list.
  local js_idle cli_idle
  js_idle=$(sed -n 's/^var IDLE_RETIRED = //p' "$REPO_ROOT/src/shell/services/Layout.js" | jq -cS .)
  cli_idle=$(sed -n "s/^SHELL_CONFIG_IDLE_RETIRED='\(.*\)'/\1/p" "$REPO_ROOT/src/cli/bin/nova-shell-config" | jq -cS .)
  [ -n "$js_idle" ]
  [ "$js_idle" = "$cli_idle" ]
}

@test "a widget Nova's bar gained is put in a bar of one's own where Nova's bar has it, once and recorded, matching Layout.js" {
  # The privacy indicator came after people had bars of their own. These
  # are the cases tests/qml/shell-json-test.qml takes Layout.upgraded
  # through, with the same ends, against Nova's bar here.
  local read
  in_effect_right() { # shell.json
    echo "$1" >"$HOME/.config/nova/shell.json"
    bash -c 'source "$1"; in_effect' _ "$REPO_ROOT/src/cli/bin/nova-shell-config" | jq -c "${2:-.bar.layout.right}"
  }
  # Before the first later neighbour this bar has, else after the nearest
  # earlier one, else at the end of the section, made where there is none.
  [ "$(in_effect_right '{"version":1,"bar":{"layout":{"right":[{"id":"nova.tray"},{"id":"nova.power"}]}}}')" = '[{"id":"nova.privacy"},{"id":"nova.tray"},{"id":"nova.power"}]' ]
  [ "$(in_effect_right '{"version":1,"bar":{"layout":{"right":[{"id":"nova.power"}]}}}')" = '[{"id":"nova.privacy"},{"id":"nova.power"}]' ]
  [ "$(in_effect_right '{"version":1,"bar":{"layout":{"left":[]}}}' .bar.layout)" = '{"left":[],"right":[{"id":"nova.privacy"}]}' ]
  # Not again where it was switched off, which keeps its entry; nor where
  # it was moved; nor where it is listed as off.
  [ "$(in_effect_right '{"version":1,"bar":{"layout":{"right":[{"id":"nova.privacy","off":true},{"id":"nova.tray"}]}}}')" = '[{"id":"nova.privacy","off":true},{"id":"nova.tray"}]' ]
  [ "$(in_effect_right '{"version":1,"bar":{"layout":{"left":["nova.privacy"],"right":[{"id":"nova.tray"}]}}}' .bar.layout)" = '{"left":["nova.privacy"],"right":[{"id":"nova.tray"}]}' ]
  [ "$(in_effect_right '{"version":1,"disabledPlugins":["nova.privacy"],"bar":{"layout":{"right":[{"id":"nova.tray"}]}}}')" = '[{"id":"nova.tray"}]' ]
  # Recorded in bar.added, put or not, next to what the bar recorded before.
  [ "$(in_effect_right '{"version":1,"bar":{"layout":{"right":[{"id":"nova.tray"}]}}}' .bar.added)" = '["nova.privacy"]' ]
  [ "$(in_effect_right '{"version":1,"disabledPlugins":["nova.privacy"],"bar":{"layout":{"right":[]}}}' .bar.added)" = '["nova.privacy"]' ]
  [ "$(in_effect_right '{"version":1,"bar":{"added":["nova.older"],"layout":{"right":[]}}}' .bar.added)" = '["nova.older","nova.privacy"]' ]
  # Once recorded, never put again: taken out by hand, it stays out.
  [ "$(in_effect_right '{"version":1,"bar":{"added":["nova.privacy"],"layout":{"right":[{"id":"nova.tray"}]}}}')" = '[{"id":"nova.tray"}]' ]
  # Not recorded while Nova's bar lacks it, as one that could not be read:
  # it is put once Nova's bar has it.
  mkdir -p "$BATS_TEST_TMPDIR/nova/default"
  jq '.bar.layout.right |= map(select(.id != "nova.privacy")) | del(.bar.added)' "$NOVA_PATH/default/shell.json" >"$BATS_TEST_TMPDIR/nova/default/shell.json"
  [ "$(NOVA_PATH="$BATS_TEST_TMPDIR/nova" in_effect_right '{"version":1,"bar":{"layout":{"right":[{"id":"nova.tray"}]}}}' '[.bar.layout.right, .bar.added]')" = '[[{"id":"nova.tray"}],null]' ]
  # Nova's own bar has them all recorded.
  [ "$(jq -c .bar.added "$NOVA_PATH/default/shell.json")" = "$(sed -n "s/^SHELL_CONFIG_ADDED='\(.*\)'/\1/p" "$REPO_ROOT/src/cli/bin/nova-shell-config" | jq -c .)" ]
  # Saved so at the next change, and not put back after it is taken out.
  echo '{"version":1,"bar":{"layout":{"right":[{"id":"nova.tray"}]}}}' >"$HOME/.config/nova/shell.json"
  nova-bar transparent true
  [ "$(settings '[.bar.layout.right, .bar.added]')" = '[[{"id":"nova.privacy"},{"id":"nova.tray"}],["nova.privacy"]]' ]
  jq '.bar.layout.right |= map(select(.id != "nova.privacy"))' "$HOME/.config/nova/shell.json" >"$HOME/.config/nova/shell.json.new"
  mv "$HOME/.config/nova/shell.json.new" "$HOME/.config/nova/shell.json"
  nova-bar transparent false
  [ "$(settings .bar.layout.right)" = '[{"id":"nova.tray"}]' ]

  # The shell's Layout.js and the CLI's nova-shell-config carry the same list.
  local js_added cli_added
  js_added=$(sed -n 's/^var ADDED = //p' "$REPO_ROOT/src/shell/services/Layout.js" | jq -cS .)
  cli_added=$(sed -n "s/^SHELL_CONFIG_ADDED='\(.*\)'/\1/p" "$REPO_ROOT/src/cli/bin/nova-shell-config" | jq -cS .)
  [ -n "$js_added" ]
  [ "$js_added" = "$cli_added" ]
}

@test "put, move and set ask the shell, with only the placement given" {
  nova-bar put nova.weather left --index 2
  nova-bar put nova.weather --after nova.clock
  nova-bar move nova.media right
  nova-bar move nova.clock --from-section left --from-index 1 --section center
  nova-bar set nova.clock format HH:mm
  nova-bar set nova.batterylife indicator true --json --section right
  nova-bar remove nova.weather
  [ "$(cat "$CALLS")" = 'shell putBarWidget nova.weather {"section":"left","index":2}
shell putBarWidget nova.weather {"after":"nova.clock"}
shell moveBarWidget nova.media {"section":"right"}
shell moveBarWidget nova.clock {"section":"center","fromSection":"left","fromIndex":1}
shell setBarWidget nova.clock format "HH:mm" {}
shell setBarWidget nova.batterylife indicator true {"section":"right"}
shell setPluginEnabled nova.weather false' ]
}

@test "a placement that cannot be is refused before the shell is asked" {
  # Words it does not take (one missing, one more, one it does not know, two
  # that cannot go together) are a usage error, 2; a value of the wrong
  # form, a failure, 1.
  for each in "2 put" "1 put nova.weather middle" "2 put nova.weather left --section right" \
    "2 put nova.weather --before a --after b" "2 put nova.weather --from-index 1" \
    "2 move nova.media left --index 0" "1 move nova.media --index -1" "2 set nova.clock" \
    "2 set nova.clock format x --before a" "1 set nova.clock format {bad --json" "2 remove a b" "2 bogus"; do
    # shellcheck disable=SC2086 # the words of each case
    run nova-bar ${each#* }
    [ "$status" -eq "${each%% *}" ]
  done
  [ ! -e "$CALLS" ]
}

@test "put: a widget the shell does not know is refused; no shell at all is no failure" {
  ANSWER=unknown run nova-bar put nova.nothing
  [ "$status" -eq 1 ]
  NOVA_SHELL_ABSENT_ATTEMPTS=2 ANSWER=absent run nova-bar put nova.weather
  [ "$status" -eq 0 ]
  [[ $output == *'not running'* ]]
}
