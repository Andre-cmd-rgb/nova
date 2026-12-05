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

# The same, for code alone: a line that is a comment does not count. Given
# <also>, a second pattern, only a line holding both counts. Given <mark>, a
# line that says why it is none, in a `// <mark>: <why>` comment after its
# code, does not count either; the words in a string are no comment.
code_holders() {
  local pattern=$1 home=$2 also=${3:-.} mark=${4:-}
  (cd "$shell" && grep -rnE --include='*.qml' --include='*.js' -e "$pattern" . |
    grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' | grep -E -- "^[^:]+:[0-9]+:.*($also)" |
    if [[ -n $mark ]]; then said_none "$mark"; else cat; fi |
    cut -d: -f1 | sed 's#^\./##' | grep -vxF -- "$home" | LC_ALL=C sort -u)
}

# The lines of grep -n's output but those whose code ends in a `// <mark>:
# <why>` comment: the first // outside the line's strings ("…", '…' and
# `…`, a backslash taking the character after it) starts its comment.
said_none() { # mark
  awk -v mark="$1" -v q="'" '{
    code = $0
    sub(/^[^:]*:[0-9]+:/, "", code)
    said = 0
    quote = ""
    for (i = 1; i <= length(code); i++) {
      c = substr(code, i, 1)
      if (quote != "") {
        if (c == "\\") i++
        else if (c == quote) quote = ""
      } else if (c == "\"" || c == q || c == "`") {
        quote = c
      } else if (substr(code, i, 2) == "//") {
        said = substr(code, i) ~ ("^//[[:space:]]*" mark ":[[:space:]]*[^[:space:]]")
        break
      }
    }
    if (!said) print
  }'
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

@test "the power mode's heading is Commons/PowerMode.js's alone" {
  # Settings said "POWER MODE" and the bar's power panel "POWER MODE, PLUGGED
  # IN" over the same choice.
  run code_holders '"POWER MODE' Commons/PowerMode.js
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

# The files of the shell that read a percentage in code, outside
# Commons/Charge.qml: a UPower device's, by any name it is given
# (UPower.displayDevice, a variable such as the battery service's old
# `pack`, a .js helper handed the device, which imports nothing). The power
# panel's facts.percentage is nova-battery-info's, the charge on the same
# scale, and no UPower reading.
upower_percent_readers() {
  local file
  (cd "$shell" && grep -rl --include='*.qml' --include='*.js' -e 'percentage' . | sed 's#^\./##' |
    LC_ALL=C sort | while IFS= read -r file; do
      [[ $file != Commons/Charge.qml ]] || continue
      if grep -vE '^[[:space:]]*//' "$file" | sed -E 's/facts\.percentage//g' |
        grep -qE "\.percentage\b|\[[\"']percentage[\"']\]"; then echo "$file"; fi
    done)
}

@test "the battery's charge is read from UPower by Commons/Charge.qml alone" {
  # The charge runs from where the battery has been seen to run out (Battery
  # Life's empty point), and low and the hibernate go by it: a place reading
  # UPower's percentage itself shows the gauge's own, which on a battery that
  # ends early says 11% as the power goes. The idle service ended Caffeine at
  # UPower's 10% itself, beside the battery service's 10% warning.
  run upower_percent_readers
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "the check finds the battery service's old reading, and the idle service's" {
  setup_scratch
  mkdir -p "$SCRATCH/shell/Commons" "$SCRATCH/shell/plugins/a" "$SCRATCH/shell/plugins/b" "$SCRATCH/shell/plugins/c"
  printf 'import Quickshell.Services.UPower\nQtObject { property real p: UPower.displayDevice.percentage }\n' >"$SCRATCH/shell/Commons/Charge.qml"
  # The battery service as it was on main before the empty point.
  printf '%s\n' 'import Quickshell.Services.UPower' 'Item {' '  function look() {' '    var pack = UPower.displayDevice' \
    '    var charge = pack && pack.isPresent ? Math.round(Number(pack.percentage || 0) * 100) : -1' '  }' '}' \
    >"$SCRATCH/shell/plugins/a/Service.qml"
  printf '%s\n' 'import Quickshell.Services.UPower' 'Item { property bool low: UPower.displayDevice?.percentage <= 0.1 }' \
    >"$SCRATCH/shell/plugins/b/Service.qml"
  # The power panel's reading of nova-battery-info, and a comment: neither.
  printf '%s\n' 'import Quickshell.Services.UPower' '// UPower.displayDevice.percentage is Charge'"'"'s' \
    'Text { text: power.facts.percentage }' >"$SCRATCH/shell/plugins/c/Panel.qml"
  # A helper handed the device, which imports nothing; and one that reads it
  # by its name in brackets.
  mkdir -p "$SCRATCH/shell/plugins/d"
  printf '%s\n' 'function charge(device) { return device.percentage }' >"$SCRATCH/shell/plugins/d/Model.js"
  printf '%s\n' 'function charge(device) { return device["percentage"] }' >"$SCRATCH/shell/plugins/d/Bits.js"
  shell=$SCRATCH/shell
  run upower_percent_readers
  teardown_scratch
  [ "$output" = $'plugins/a/Service.qml\nplugins/b/Service.qml\nplugins/d/Bits.js\nplugins/d/Model.js' ]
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

@test "a WPA Enterprise profile is made by the network panel's bin/join-enterprise alone" {
  # Its server is checked there before the password goes to it. A second
  # place making such a profile of its own (Settings' Wi-Fi page joining
  # one, say) would have to check it as well: the first such profile had no
  # check, and gave the password's exchange to any radio with the network's
  # name. Settings sends enterprise networks to the bar's Wi-Fi menu
  # instead. A line that is a comment (# or //) does not count.
  run bash -c "cd '$REPO_ROOT' && grep -rnE -e '802-1x\.|wpa-eap' src data installer |
    grep -vE '^[^:]+:[0-9]+:[[:space:]]*(#|//)' | cut -d: -f1 | LC_ALL=C sort -u"
  [ "$status" -eq 0 ]
  [ "$output" = "src/shell/plugins/panels/network/bin/join-enterprise" ]
}

# An enterprise security type by its name, whatever is done with it: a
# comparison either way round, a case, a list it is looked up in.
enterprise_types='WifiSecurityType\.(Wpa2Eap|WpaEap|Wpa3SuiteB192)\b'

@test "whether a network is an enterprise one is Commons/Wifi.js's alone" {
  # The bar's Wi-Fi menu and Settings' Wi-Fi page each compared the
  # security with WPA and WPA2 Enterprise themselves, and both left out
  # WPA3 Enterprise, which the menu then offered a passphrase alone. Both
  # ask Wifi.isEnterprise, given the types.
  run code_holders "$enterprise_types" Commons/Wifi.js
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "the check finds a place telling an enterprise network itself, however it does" {
  setup_scratch
  mkdir -p "$SCRATCH/shell/Commons" "$SCRATCH/shell/plugins/a"
  printf 'function isEnterprise(s, types) { return s === types.Wpa2Eap }\n' >"$SCRATCH/shell/Commons/Wifi.js"
  printf 'Item { property bool eap: WifiSecurityType.Wpa2Eap === row.security }\n' >"$SCRATCH/shell/plugins/a/Back.qml"
  printf 'switch (s) { case WifiSecurityType.WpaEap: return true }\n' >"$SCRATCH/shell/plugins/a/Case.js"
  printf 'var eap = [WifiSecurityType.Wpa3SuiteB192].includes(s)\n' >"$SCRATCH/shell/plugins/a/List.js"
  printf 'Item { property bool eap: Wifi.isEnterprise(row.security, WifiSecurityType) }\n' >"$SCRATCH/shell/plugins/a/Good.qml"
  printf '// WifiSecurityType.Wpa2Eap is one\n' >"$SCRATCH/shell/plugins/a/Said.js"
  shell=$SCRATCH/shell
  run code_holders "$enterprise_types" Commons/Wifi.js
  teardown_scratch
  [ "$output" = "plugins/a/Back.qml
plugins/a/Case.js
plugins/a/List.js" ]
}

@test "how long the computer waits before it locks is Commons/IdleTimes.js's alone" {
  # A default of its own (300 s) beside the lock's: the idle service read
  # idle.lock its own way, and a null there never locked while Settings and
  # nova idle lock said 5 min.
  run code_holders '[Ll]ock[^0-9]*[^0-9.]300\b' Commons/IdleTimes.js
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "the idle times' defaults are Nova's shell.json's" {
  # A shell.json without them goes by these; Nova's own sets them, which is
  # what a computer starts with.
  run sed -n -E 's/^var DEFAULTS = \{ lock: ([0-9]+), screenOff: ([0-9]+), screenOffOnBattery: ([0-9]+) \}$/\1 \2 \3/p' "$shell/Commons/IdleTimes.js"
  [ "$status" -eq 0 ]
  [ -n "$output" ]
  [ "$output" = "$(jq -r '"\(.idle.lock) \(.idle.screenOff) \(.idle.screenOffOnBattery)"' "$REPO_ROOT/data/defaults/shell.json")" ]
  # And those are all the times Nova's shell.json has.
  [ "$(jq -c '.idle | keys' "$REPO_ROOT/data/defaults/shell.json")" = '["lock","screenOff","screenOffOnBattery"]' ]
}

@test "how long the screens stay on under the lock is Commons/IdleTimes.js's alone" {
  # The lock's own 5 s to dark, a number in its timer, went by no setting and
  # no power source.
  run code_holders '(screenOff|blank|dark)[^0-9]*[^0-9.](5000|60|300)\b' Commons/IdleTimes.js
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "the month's mobile data is put in words by Commons/DataUsage.qml alone" {
  # The bar's card and Settings → Mobile Data each had their own: 1.5 MB on
  # one was 2 MB on the other, and kB beside KB.
  run bash -c "cd '$shell' && grep -rnE --include='*.qml' --include='*.js' -e 'used_bytes|next_reset' . |
    grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' | grep -vE 'DataUsage\.(bytes|resetDay)\(' | grep -v '^\./Commons/DataUsage\.qml:'"
  [ "$output" = "" ]
}

@test "a sound device is named, and the inputs are listed, by Commons/AudioNodes.js alone" {
  # Settings → Sound, the bar's audio panel and Settings → Dictation each
  # named a device their own way, and listed the inputs by rules of their
  # own: a microphone could be "sof-soundwire Digital Microphones" in one and
  # "Digital Microphone" in another. The words every device says, taken off
  # its name, mark a place that names one by itself.
  run code_holders 'sof-soundwire|Microphones\\b' Commons/AudioNodes.js
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
  # And the shell's own capture stream, left out of the inputs.
  run code_holders '!==? *"quickshell"' Commons/AudioNodes.js
  [ "$output" = "" ]
  # And a Bluetooth headset's microphone, told by WirePlumber's names for it.
  run code_holders 'bluez_' Commons/AudioNodes.js
  [ "$output" = "" ]
}

# A time of day written by hand: a format with hours of its own (HH:mm, also
# H:mm and h:mm, HH.mm, and H 'h' mm with a word quoted between; an hour
# alone, "h AP", or "HH" as a pattern), an hour put together (":00", the
# hours and a colon added to a string: h + ":", or in a template, ${h}:),
# each in either quotes, or the locale's time format: asked for
# (timeFormat, dateTimeFormat), or what Qt and a Date give with no pattern
# or with one of the locale's (Qt.formatTime(t), toLocaleString(locale,
# Locale.ShortFormat), locale.toString(d), locale.toString(d,
# Locale.ShortFormat), toTimeString()), their arguments' brackets three
# deep. A number's toLocaleString, with its "f", a toString without the
# locale's format, and a pattern held in a name are no time.
ARGUMENTS='([^,()]|\(([^()]|\(([^()]|\([^()]*\))*\))*\))*'
LOCALE_TIME='(formatTime|formatDateTime|toLocaleString)\('$ARGUMENTS'(\)|, *(Locale|Qt)\.[A-Z])|toString\('$ARGUMENTS', *(Locale|Qt)\.[A-Z]|[Ll]ocale(\([^()]*\))?\.toString\('$ARGUMENTS'\)|toTimeString\('
Q="[\"']"
HOUR_ALONE=$Q'(HH?|hh?) *[Aa][Pp]?'$Q'|(formatTime|formatDateTime|toString)\('$ARGUMENTS', *'$Q'(HH?|hh?)'$Q
HOUR_JOINED=$Q':00'$Q'|(getHours\(\)|\b(h|hh|hours?))\)? *\+ *'$Q':'$Q'|padStart\(2, *'$Q'0'$Q'\) *\+ *'$Q':'$Q'|\$\{[^{}]*(\b[Hh]{1,2}\b|[Hh]ours?)[^{}]*\}:'
HOURS_BY_HAND="\\b(HH?|hh?)([:.]| *'[^']*' *)mm|"$HOUR_JOINED'|toLocaleTimeString|[Tt]imeFormat\(|'$HOUR_ALONE'|'$LOCALE_TIME

# And a second pass, for an hour joined to what follows in more ways than
# one pattern can tell: a line that names an hour (h, hh, hours, hour12,
# getUTCHours(), a % 12) and puts parts together with a colon or a dot, by
# adding one to a string (+ ":", or a dot between two: + "." +), by a list
# joined with one (join(":")), in Qt's "%1:%2", or in a template's
# ${...}:${...} or ${...}.${...}. A dot that ends a sentence (hours + ".")
# and a time read rather than written (split(":")) are none. A line that only
# looks like one (a size's w + ":" + h) says why in a `// single-source:
# <why>` comment after its code, and the shell has few of those (none
# today); the first pass, a time's own pattern, takes none.
JOINED_BY_HAND=$Q':'$Q' *\+|\+ *'$Q':'$Q'|\+ *'$Q'\.'$Q' *\+|join\( *'$Q'[:.]'$Q' *\)|'$Q'%[0-9][:.]%[0-9]|\}[:.]\$\{'
HOUR_NAMED='[Hh]our|\b[Hh]{1,2}\b|% *12\b'

# The files that write a time of day by hand, by either pass.
hours_by_hand() {
  { code_holders "$HOURS_BY_HAND" Commons/ClockFormat.js
    code_holders "$JOINED_BY_HAND" Commons/ClockFormat.js "$HOUR_NAMED" single-source; } | LC_ALL=C sort -u
}

@test "a time of day takes its hours from the bar clock's format, through Commons/ClockFormat.js alone" {
  # The calendar showed 10:40 PM under en_US while the bar showed 22:40:
  # each picked its hours its own way, and Night Light's hours, Battery's and
  # Screen Time's charts and the file picker stayed on 24 hours. Listed: the
  # clock's own formats (its presets, the walk's last resort), Nova's
  # default shell.json in the shell, and Language & Region's example of a
  # region's own time.
  run hours_by_hand
  [ "$status" -eq 0 ]
  [ "$output" = "plugins/panels/clock/Model.js
plugins/settings/RegionModel.js
services/ShellJson.qml" ]
}

@test "the check finds an hour put together by hand, in each way" {
  setup_scratch
  mkdir -p "$SCRATCH/shell/Commons" "$SCRATCH/shell/plugins/a"
  printf 'function timePattern(t) { return t ? "HH:mm" : "h:mm AP" }\n' >"$SCRATCH/shell/Commons/ClockFormat.js"
  printf 'Text { text: Qt.formatTime(t, "H:mm") }\n' >"$SCRATCH/shell/plugins/a/One.qml"
  printf 'var l = hour + ":00"\n' >"$SCRATCH/shell/plugins/a/Two.js"
  printf 'var l = two(d.getHours()) + ":" + two(d.getMinutes())\n' >"$SCRATCH/shell/plugins/a/Three.js"
  printf 'var l = String(h).padStart(2, "0") + ":" + m\n' >"$SCRATCH/shell/plugins/a/Four.js"
  printf 'var l = d.toLocaleTimeString(locale)\n' >"$SCRATCH/shell/plugins/a/Five.js"
  printf 'Text { text: time.toLocaleString(Qt.locale(), Locale.ShortFormat) }\n' >"$SCRATCH/shell/plugins/a/Six.qml"
  printf 'Text { text: Qt.formatTime(t) }\n' >"$SCRATCH/shell/plugins/a/Seven.qml"
  printf 'Text { text: Qt.formatDateTime(new Date(), Qt.DefaultLocaleShortDate) }\n' >"$SCRATCH/shell/plugins/a/Eight.qml"
  printf 'var l = d.toLocaleString()\n' >"$SCRATCH/shell/plugins/a/Nine.js"
  printf 'Text { text: Qt.locale().toString(when, Locale.ShortFormat) }\n' >"$SCRATCH/shell/plugins/a/Ten.qml"
  printf 'var f = Qt.locale().dateTimeFormat(Locale.ShortFormat)\n' >"$SCRATCH/shell/plugins/a/Eleven.js"
  printf 'var l = Qt.formatTime(new Date(Date.now()))\n' >"$SCRATCH/shell/plugins/a/Twelve.js"
  printf 'Text { text: Qt.formatTime(t, "h AP") }\n' >"$SCRATCH/shell/plugins/a/Thirteen.qml"
  printf 'var l = d.toTimeString()\n' >"$SCRATCH/shell/plugins/a/Fourteen.js"
  printf 'Text { text: Qt.locale().toString(when) }\n' >"$SCRATCH/shell/plugins/a/Fifteen.qml"
  printf 'var l = Qt.formatTime(new Date(Date.parse(String(x))))\n' >"$SCRATCH/shell/plugins/a/Sixteen.js"
  printf 'var l = h + ":" + m\n' >"$SCRATCH/shell/plugins/a/Seventeen.js"
  printf 'var l = Qt.formatTime(t, "HH") + "h"\n' >"$SCRATCH/shell/plugins/a/Eighteen.js"
  printf 'Text { text: Qt.formatTime(t, "HH.mm") }\n' >"$SCRATCH/shell/plugins/a/Nineteen.qml"
  printf "var l = h + ':' + m\\n" >"$SCRATCH/shell/plugins/a/Twenty.js"
  printf 'var l = `${pad(d.getHours())}:${pad(d.getMinutes())}`\n' >"$SCRATCH/shell/plugins/a/TwentyOne.js"
  printf "Text { text: Qt.formatTime(t, \"H 'h' mm\") }\\n" >"$SCRATCH/shell/plugins/a/TwentyTwo.qml"
  printf "var l = String(n) + ':00'\\n" >"$SCRATCH/shell/plugins/a/TwentyThree.js"
  printf "var f = 'h AP'\\n" >"$SCRATCH/shell/plugins/a/TwentyFour.js"
  printf 'Text { text: ClockFormat.timeOf(t, true) }\n// as "HH:mm"\n' >"$SCRATCH/shell/plugins/a/Good.qml"
  # A number in the locale's way, and a date in a pattern of its own.
  printf 'var n = Number(x).toLocaleString(Qt.locale(), "f", 2)\nvar d = Qt.formatDateTime(when, pattern)\nvar e = Qt.formatDate(when, Locale.LongFormat)\n' >"$SCRATCH/shell/plugins/a/Good.js"
  printf 'var h = n.toString(16)\nvar s = String(x).toString()\nvar d = Qt.formatDate(new Date(Date.now()), Locale.LongFormat)\nvar p = Qt.formatDateTime(new Date(Date.now()), pattern)\n' >>"$SCRATCH/shell/plugins/a/Good.js"
  # A key, a size and a duration's letters are no hours.
  printf 'if (text === "h" || t === "H") walk()\nvar w = width + ":" + height\nvar i = h + "H" + m + "M"\nvar n = Qt.locale().toString(n, "f", 2)\n' >>"$SCRATCH/shell/plugins/a/Good.js"
  # Nor an address and its port in a template, a key's 'h', or a size.
  printf "var u = \`\${host}:\${port}\`\\nif (key === 'h') walk()\\nvar s = w + 'x' + h\\n" >>"$SCRATCH/shell/plugins/a/Good.js"
  shell=$SCRATCH/shell
  run hours_by_hand
  teardown_scratch
  [ "$output" = "plugins/a/Eight.qml
plugins/a/Eighteen.js
plugins/a/Eleven.js
plugins/a/Fifteen.qml
plugins/a/Five.js
plugins/a/Four.js
plugins/a/Fourteen.js
plugins/a/Nine.js
plugins/a/Nineteen.qml
plugins/a/One.qml
plugins/a/Seven.qml
plugins/a/Seventeen.js
plugins/a/Six.qml
plugins/a/Sixteen.js
plugins/a/Ten.qml
plugins/a/Thirteen.qml
plugins/a/Three.js
plugins/a/Twelve.js
plugins/a/Twenty.js
plugins/a/TwentyFour.js
plugins/a/TwentyOne.js
plugins/a/TwentyThree.js
plugins/a/TwentyTwo.qml
plugins/a/Two.js" ]
}

@test "the check's second pass finds an hour joined to its minutes by hand, in each way" {
  setup_scratch
  mkdir -p "$SCRATCH/shell/Commons" "$SCRATCH/shell/plugins/b"
  printf 'function hourOf(t) { return Qt.formatTime(t, "HH") + ":00" }\n' >"$SCRATCH/shell/Commons/ClockFormat.js"
  local b=$SCRATCH/shell/plugins/b
  printf '%s\n' 'var l = (h % 12 || 12) + ":" + two(m) + (h < 12 ? " AM" : " PM")' >"$b/Twelve.js"
  printf '%s\n' 'var l = ("0" + h).slice(-2) + ":" + ("0" + m).slice(-2)' >"$b/Sliced.js"
  printf '%s\n' 'var l = [pad(h), pad(m)].join(":")' >"$b/Joined.js"
  printf '%s\n' 'Text { text: "%1:%2".arg(h).arg(m) }' >"$b/Arg.qml"
  printf '%s\n' 'var l = `${h}.${m}`' >"$b/Template.js"
  printf '%s\n' 'var l = h + "." + m' >"$b/Dot.js"
  printf '%s\n' 'var l = d.getUTCHours() + ":" + d.getUTCMinutes()' >"$b/Utc.js"
  printf '%s\n' "var l = hour12 + ':' + minutes" >"$b/HourTwelve.js"
  # None: a key and its value, a section and its name, a sentence that ends
  # with the hours, a time read rather than written, and one in a comment.
  printf '%s\n' 'var k = kind + ":" + target.id' 'var c = shellValues[section + "." + key]' \
    'var s = "Back in " + hours + "."' 'var [h, m] = text.split(":")' '// as h + ":" + m' >"$b/Good.js"
  shell=$SCRATCH/shell
  run hours_by_hand
  teardown_scratch
  [ "$output" = "plugins/b/Arg.qml
plugins/b/Dot.js
plugins/b/HourTwelve.js
plugins/b/Joined.js
plugins/b/Sliced.js
plugins/b/Template.js
plugins/b/Twelve.js
plugins/b/Utc.js" ]
}

@test "a line the second pass would take says why it is none, and only that line is left out" {
  setup_scratch
  mkdir -p "$SCRATCH/shell/Commons" "$SCRATCH/shell/plugins/c"
  printf 'function hourOf(t) { return Qt.formatTime(t, "HH") + ":00" }\n' >"$SCRATCH/shell/Commons/ClockFormat.js"
  local c=$SCRATCH/shell/plugins/c
  # Left out: a size joined with a colon, its h no hour, saying so (in
  # words with a quote of their own too).
  printf '%s\n' 'var s = rect.w + ":" + rect.h // single-source: a size, width:height' >"$c/Size.js"
  printf '%s\n' "var s = rect.w + ':' + rect.h // single-source: a size's \"width:height\"" >"$c/Quoted.js"
  # Found: the same saying no why, or saying it on the line above; a file
  # whose other line joins an hour; and the first pass's own find.
  printf '%s\n' 'var s = rect.w + ":" + rect.h // single-source:' >"$c/NoWhy.js"
  printf '%s\n' '// single-source: a size' 'var s = rect.w + ":" + rect.h' >"$c/Above.js"
  printf '%s\n' 'var s = rect.w + ":" + rect.h // single-source: a size' 'var l = h + ":" + m' >"$c/Both.js"
  printf '%s\n' 'Text { text: Qt.formatTime(t, "H:mm") } // single-source: its own' >"$c/First.qml"
  # Left out: a comment after a string with a // of its own.
  printf '%s\n' 'var s = "http://x/" + rect.w + ":" + rect.h // single-source: a size' >"$c/Url.js"
  # Found: the words in a string, where they are no comment, in each kind
  # of quote, one past a quote its backslash takes.
  printf '%s\n' 'var s = rect.w + ":" + rect.h + " // single-source: a size"' >"$c/InDouble.js"
  printf '%s\n' "var s = rect.w + ':' + rect.h + 'it\\'s // single-source: a size'" >"$c/InSingle.js"
  printf '%s\n' 'var s = `${rect.w}:${rect.h} // single-source: a size`' >"$c/InTemplate.js"
  shell=$SCRATCH/shell
  run hours_by_hand
  teardown_scratch
  [ "$output" = "plugins/c/Above.js
plugins/c/Both.js
plugins/c/First.qml
plugins/c/InDouble.js
plugins/c/InSingle.js
plugins/c/InTemplate.js
plugins/c/NoWhy.js" ]
}

@test "the lines the hours check leaves out, each saying why, are few: none today" {
  # A // single-source: comment hides its line from the second pass, which
  # finds an hour joined by hand, so each one shows here, in the diff that
  # adds it, and raises this count.
  run bash -c "cd '$shell' && grep -rn --include='*.qml' --include='*.js' 'single-source:' . | wc -l"
  [ "$status" -eq 0 ]
  [ "$output" -le 0 ]
}

@test "every place that shows a time of day takes its hours from ClockFormat.js" {
  # Night Light's and Do Not Disturb's hours (HoursLine), Battery's and
  # Screen Time's charts and the file picker once wrote theirs by hand, and
  # the clipboard kept a picture's as date(1) wrote it.
  local file wrong=()
  for file in plugins/calendar/Panel.qml plugins/calendar/Service.qml plugins/panels/clock/BarWidget.qml \
    plugins/settings/NightLightView.qml plugins/settings/NotificationsView.qml plugins/settings/HoursLine.qml \
    plugins/settings/BatteryLifeView.qml plugins/settings/ScreenTimeView.qml plugins/settings/DateTimeView.qml \
    plugins/settings/DateTimeModel.js plugins/file-picker/FilePicker.qml plugins/file-picker/FilePickerModel.js \
    plugins/clipboard/Clipboard.qml plugins/clipboard/ClipboardHistory.js; do
    grep -E 'ClockFormat\.(timeOf|hourOf|shownTime|timePattern|twentyFourIn|twentyFourHour)\(' "$shell/$file" >/dev/null || wrong+=("$file")
  done
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
}

@test "Nova's clock format is the same in ClockFormat.js, the shell's default and data/defaults" {
  run sed -n -E 's/^var DEFAULT = "(.*)"$/\1/p' "$shell/Commons/ClockFormat.js"
  [ -n "$output" ]
  [ "$output" = "$(jq -r '[.bar.layout[][] | objects | select(.id == "nova.clock")][0].format' "$REPO_ROOT/data/defaults/shell.json")" ]
  grep -qF "{ id: \"nova.clock\", format: \"$output\" }" "$shell/services/ShellJson.qml"
}
