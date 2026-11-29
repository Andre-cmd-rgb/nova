#!/usr/bin/env bats

# One fact, one home. Where two parts of the shell show the same thing (a
# power mode's name, a Wi-Fi network's bars), each worked it out once by
# itself, and the two drifted apart: the menu listed "power-saver" where
# Settings said "Power Saver". Each such fact now has a file of its own, which
# every place that shows it reads. Each test below finds, by its text, a place
# that works the fact out again by itself.
#
# A place listed beside a fact still does it itself, with the reason: it
# fails this test once it no longer does, so that the list keeps up.

load ../test_helper

shell=$REPO_ROOT/src/shell

# The QML and JavaScript files of the shell holding <pattern> (grep -E), one a
# line, sorted, outside <home>.
holders() {
  local pattern=$1 home=$2
  (cd "$shell" && grep -rlE --include='*.qml' --include='*.js' -e "$pattern" . |
    sed 's#^\./##' | grep -vxF -- "$home" | LC_ALL=C sort)
}

@test "a power mode is named, and given its icon, by Commons/PowerMode.js alone" {
  # power-profiles-daemon's name for a mode, as a string to compare with or
  # look up: a place that turns it into words or an icon of its own.
  waiting=(
    plugins/batterylife/BarWidget.qml # its own words ("Saver") and icons; the battery's time left is being redone there
    plugins/panels/power/Model.js     # the bar's battery panel's icons, its words beside them; likewise
  )
  run holders '"power-saver"' Commons/PowerMode.js
  [ "$status" -eq 0 ]
  diff <(printf '%s\n' "$output") <(printf '%s\n' "${waiting[@]}" | LC_ALL=C sort)
}

@test "the check finds a place naming a mode itself" {
  setup_scratch
  mkdir -p "$SCRATCH/shell/Commons" "$SCRATCH/shell/plugins/a"
  printf 'var NAMES = { "power-saver": "Power Saver" }\n' >"$SCRATCH/shell/Commons/PowerMode.js"
  printf 'Text { text: mode === "power-saver" ? "Saver" : mode }\n' >"$SCRATCH/shell/plugins/a/View.qml"
  printf 'Text { text: PowerMode.name(mode) }\n' >"$SCRATCH/shell/plugins/a/Good.qml"
  shell=$SCRATCH/shell
  run holders '"power-saver"' Commons/PowerMode.js
  teardown_scratch
  [ "$output" = "plugins/a/View.qml" ]
}

@test "a Wi-Fi network's bars, and what its row says, are Commons/Wifi.js's alone" {
  # The bars' glyphs (the bar's own glyph for no Wi-Fi is not one), and the
  # words only a failed or slow join is told in: the bar's Wi-Fi menu and
  # Settings' Wi-Fi page each had theirs, and the same network read two bars
  # in one and three in the other.
  run holders '󰤯|󰤟|󰤢|󰤥|󰤨|Passphrase required|Timed out connecting' Commons/Wifi.js
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}
