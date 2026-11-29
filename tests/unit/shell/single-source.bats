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

# The same, for code alone: a line that is a comment does not count.
code_holders() {
  local pattern=$1 home=$2
  (cd "$shell" && grep -rnE --include='*.qml' --include='*.js' -e "$pattern" . |
    grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' | cut -d: -f1 | sed 's#^\./##' | grep -vxF -- "$home" | LC_ALL=C sort -u)
}

@test "a power mode is named, and given its icon, by Commons/PowerMode.js alone" {
  # power-profiles-daemon's name for a mode, as a string to compare with or
  # look up: a place that turns it into words or an icon of its own. The bar's
  # battery panel said "Power-saver" and Battery Life "Saver". A comment that
  # quotes one (the menu's search) names nothing.
  run code_holders '"power-saver"' Commons/PowerMode.js
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "the power modes on offer are read, and set, by Commons/PowerModes.qml alone" {
  # The bar's battery panel, Battery Life and Settings each read the list
  # (nova-power-profile list --active-state) and parsed it their own way, and
  # set a mode themselves: a mode chosen in one showed in another only at its
  # next read. Nova's own scripts take no copy either. Both the split form
  # ("nova-power-profile", "set") and one string ("nova-power-profile set")
  # count.
  #
  # Listed: the menu (MenuSource.qml) lists and sets the modes through its
  # bash providers, as it does fonts, and runs the pick detached, so
  # Settings → Performance, if open, shows a mode chosen there at its next
  # read.
  run code_holders 'nova-power-profile[", ]+(list|get|set)|active-state' Commons/PowerModes.qml
  [ "$status" -eq 0 ]
  [ "$output" = "plugins/menu/MenuSource.qml" ]
  run grep -rl -- '--active-state' "$REPO_ROOT/src/cli" "$REPO_ROOT/data" "$REPO_ROOT/installer"
  [ "$output" = "$REPO_ROOT/src/cli/bin/nova-power-profile" ]
}

@test "the check finds a place naming a mode itself" {
  setup_scratch
  mkdir -p "$SCRATCH/shell/Commons" "$SCRATCH/shell/plugins/a"
  printf 'var NAMES = { "power-saver": "Power Saver" }\n' >"$SCRATCH/shell/Commons/PowerMode.js"
  printf 'Text { text: mode === "power-saver" ? "Saver" : mode }\n' >"$SCRATCH/shell/plugins/a/View.qml"
  printf 'Text { text: PowerMode.name(mode) }\n' >"$SCRATCH/shell/plugins/a/Good.qml"
  shell=$SCRATCH/shell
  printf '// "power-saver" finds Power Saver\n' >"$SCRATCH/shell/plugins/a/Said.js"
  run code_holders '"power-saver"' Commons/PowerMode.js
  teardown_scratch
  [ "$output" = "plugins/a/View.qml" ]
}

@test "the battery's charge is read from UPower by Commons/Charge.qml alone" {
  # The charge runs from where the battery has been seen to run out (Battery
  # Life's empty point), and low and the hibernate go by it: a place reading
  # UPower's percentage itself shows the gauge's own, which on a battery that
  # ends early says 11% as the power goes. The idle service ended Caffeine at
  # UPower's 10% itself, beside the battery service's 10% warning.
  run code_holders '([Dd]evice|displayDevice)\??\.percentage' Commons/Charge.qml
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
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

@test "how long the computer waits before the screensaver and the lock is Commons/IdleTimes.js's alone" {
  # A default of its own (180 s, 300 s) beside one of the two: the idle
  # service read idle.lock its own way, and a null there never locked while
  # Settings and nova idle lock said 5 min.
  run code_holders '(screensaver|[Ll]ock)[^0-9]*[^0-9.](180|300)\b' Commons/IdleTimes.js
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "the idle times' defaults are Nova's shell.json's" {
  # A shell.json without them goes by these; Nova's own sets them, which is
  # what a computer starts with.
  run sed -n -E 's/^var DEFAULTS = \{ screensaver: ([0-9]+), lock: ([0-9]+) \}$/\1 \2/p' "$shell/Commons/IdleTimes.js"
  [ "$status" -eq 0 ]
  [ -n "$output" ]
  [ "$output" = "$(jq -r '"\(.idle.screensaver) \(.idle.lock)"' "$REPO_ROOT/data/defaults/shell.json")" ]
}

@test "the month's mobile data is put in words by Commons/DataUsage.qml alone" {
  # The bar's card and Settings → Mobile Data each had their own: 1.5 MB on
  # one was 2 MB on the other, and kB beside KB.
  run bash -c "cd '$shell' && grep -rnE --include='*.qml' --include='*.js' -e 'used_bytes|next_reset' . |
    grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' | grep -vE 'DataUsage\.(bytes|resetDay)\(' | grep -v '^\./Commons/DataUsage\.qml:'"
  [ "$output" = "" ]
}
