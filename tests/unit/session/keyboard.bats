#!/usr/bin/env bats

# data/hypr/keyboard.lua, which the session's input.lua and the login greeter
# both take the keyboard layout from, against scratch files in /etc; and
# the layouts Settings keeps, against a stand-in for Hyprland's options.

load ../test_helper

setup() {
  setup_scratch
  sed "s,\"/etc/vconsole.conf,\"$SCRATCH/vconsole.conf,; s,\"/etc/X11/xorg.conf.d/,\"$SCRATCH/,; s,\"/usr/share/systemd/,\"$SCRATCH/," \
    "$REPO_ROOT/data/hypr/keyboard.lua" >"$SCRATCH/keyboard.lua"
  # As systemd has it, tabs and all.
  printf '%s\t\t%s\t%s\t\t%s\t%s\t\t-\n' '# keymap' layout model variant options it it pc105 - terminate:ctrl_alt_bksp \
    de-latin1-nodeadkeys de pc105 nodeadkeys - ru ru,us pc105 - grp:shifts_toggle >"$SCRATCH/kbd-model-map"
}

teardown() { teardown_scratch; }

layout() {
  KEYBOARD="$SCRATCH/keyboard.lua" lua -e \
    'local k = dofile(os.getenv("KEYBOARD")).layout(); io.write(k.layout, "|", k.variant, "|", k.options)' </dev/null
}

@test "the installer's layout and variant, as written" {
  printf 'KEYMAP=de-latin1-nodeadkeys\nXKBLAYOUT=de\nXKBVARIANT="nodeadkeys"\n' >"$SCRATCH/vconsole.conf"
  [ "$(layout)" = "de|nodeadkeys|" ]
}

@test "a non-Latin layout comes second, after US, switched with both Alts" {
  printf 'XKBLAYOUT=ru\n' >"$SCRATCH/vconsole.conf"
  [ "$(layout)" = "us,ru|,|grp:alts_toggle" ]
}

@test "vconsole.conf as a person writes it: spaces, quotes, comments, and the last line of a name" {
  printf '%s\n' '# XKBLAYOUT=fr' '  XKBLAYOUT = "gb"   # the office' "XKBVARIANT='extd'" \
    'XKBLAYOUTS=xx' 'XKBLAYOUT=de' 'XKBVARIANTX=no' >"$SCRATCH/vconsole.conf"
  [ "$(layout)" = "de|extd|" ]
  printf '%s\n' 'XKBLAYOUT="ru,us"' 'XKBVARIANT=' >"$SCRATCH/vconsole.conf"
  [ "$(layout)" = "us,ru|,|grp:alts_toggle" ]
}

@test "two layouts and the keys that switch them, as CachyOS's installer writes them for Russian" {
  printf '%s\n' KEYMAP=ruwin_alt_sh-UTF-8 XKBLAYOUT=us,ru XKBMODEL=pc105 XKBVARIANT=, XKBOPTIONS=grp:alt_shift_toggle >"$SCRATCH/vconsole.conf"
  [ "$(layout)" = "us,ru|,|grp:alt_shift_toggle" ]
}

@test "two layouts that nothing says how to switch: both Alts, beside the options there are" {
  printf '%s\n' XKBLAYOUT=us,gr XKBOPTIONS=caps:escape,grp_led:scroll >"$SCRATCH/vconsole.conf"
  [ "$(layout)" = "us,gr|,|caps:escape,grp_led:scroll,grp:alts_toggle" ]
}

@test "the layout in X11's file alone, where CachyOS's installer for the terminal writes it" {
  printf 'KEYMAP=it\nFONT=ter-v16n\n' >"$SCRATCH/vconsole.conf"
  printf '%s\n' 'Section "InputClass"' '    Identifier "system-keyboard"' '    MatchIsKeyboard "on"' \
    '    Option "XkbLayout" "it"' '    Option "XkbVariant" "winkeys"' 'EndSection' >"$SCRATCH/00-keyboard.conf"
  [ "$(layout)" = "it|winkeys|" ]
}

@test "the console's keymap alone: the layout systemd takes it for" {
  printf 'KEYMAP=de-latin1-nodeadkeys\n' >"$SCRATCH/vconsole.conf"
  [ "$(layout)" = "de|nodeadkeys|" ]
  printf 'KEYMAP=ru\n' >"$SCRATCH/vconsole.conf"
  [ "$(layout)" = "us,ru|,|grp:shifts_toggle" ]
  printf 'KEYMAP=of-my-own\n' >"$SCRATCH/vconsole.conf"
  [ "$(layout)" = "us||" ]
}

@test "none of it: US" {
  rm "$SCRATCH/kbd-model-map"
  [ "$(layout)" = "us||" ]
}

@test "every layout of xkb's without Latin letters is known for one" {
  local layout missing=''
  known=" $(sed -n 's/^local NON_LATIN = "\(.*\)"$/\1/p' "$REPO_ROOT/data/hypr/keyboard.lua") "
  # Not for a language: braille, and the signs of APL.
  for layout in $(awk '/^! / { on = ($2 == "layout"); next } on && $1 !~ /^(apl|bqn|brai|custom)$/ { print $1 }' /usr/share/X11/xkb/rules/evdev.lst); do
    [ "$(xkbcli compile-keymap --layout "$layout" 2>/dev/null | grep -cE '\[[[:space:]]*[a-z],[[:space:]]*[A-Z]')" -gt 9 ] || [[ $known == *" $layout "* ]] || missing+=" $layout"
  done
  [ -z "$missing" ] || { echo "not in NON_LATIN:$missing"; false; }
}

# M.chosen, for the layouts Settings keeps (nova input): <lua lists and
# switch>, with the options Hyprland has so far as <options>.
chosen() { # options args
  KEYBOARD="$SCRATCH/keyboard.lua" OPTIONS="$1" lua -e '
    hl = { get_config = function(key) if key == "input.kb_options" then return os.getenv("OPTIONS") end end }
    local k = dofile(os.getenv("KEYBOARD")).chosen('"$2"')
    io.write(k.kb_layout, "|", k.kb_variant, "|", k.kb_options)' </dev/null
}

@test "Settings' layouts: the options set so far kept, their switch replaced by the one chosen" {
  [ "$(chosen 'compose:menu,grp:alts_toggle,ctrl:nocaps' '{ "us", "de" }, { "", "nodeadkeys" }, "grp:alt_shift_toggle"')" = \
    "us,de|,nodeadkeys|compose:menu,ctrl:nocaps,grp:alt_shift_toggle" ]
  [ "$(chosen 'compose:menu,grp:alts_toggle' '{ "us", "de" }, { "", "" }, ""')" = "us,de|,|compose:menu" ]
  [ "$(chosen 'compose:menu' '{ "de" }, { "" }, "grp:alts_toggle"')" = "de||compose:menu" ]
}

@test "Settings' layouts with no switch chosen: the one set so far, else both Alts" {
  [ "$(chosen 'compose:menu,grp:ctrl_shift_toggle' '{ "us", "de" }, { "", "" }, nil')" = "us,de|,|compose:menu,grp:ctrl_shift_toggle" ]
  [ "$(chosen 'compose:menu' '{ "us", "de" }, { "", "" }, nil')" = "us,de|,|compose:menu,grp:alts_toggle" ]
  [ "$(chosen '' '{ "fr" }, { "" }, nil')" = "fr||" ]
}

@test "Settings' layouts: a non-Latin one first gets US ahead of it" {
  [ "$(chosen 'compose:menu' '{ "ru", "de" }, { "phonetic", "" }, ""')" = "us,ru,de|,phonetic,|compose:menu" ]
  # The US among them moved up, with its variant, rather than a second one.
  [ "$(chosen '' '{ "ru", "de", "us", "fr" }, { "", "", "intl", "" }, ""')" = "us,ru,de,fr|intl,,,|" ]
}

@test "a variant goes by its own letters, not by its layout's" {
  printf 'XKBLAYOUT=rs\nXKBVARIANT=latin\n' >"$SCRATCH/vconsole.conf"
  [ "$(layout)" = "rs|latin|" ]
  printf 'XKBLAYOUT=us\nXKBVARIANT=rus\n' >"$SCRATCH/vconsole.conf"
  [ "$(layout)" = "us,us|,rus|grp:alts_toggle" ]
}

@test "the greeter takes its layout from the same file, and starts without it" {
  grep -q 'dofile("/usr/share/nova/default/hypr/keyboard.lua")' "$REPO_ROOT/data/session/greeter/greeter-hyprland.lua"
  grep -q 'pcall' "$REPO_ROOT/data/session/greeter/greeter-hyprland.lua"
}
