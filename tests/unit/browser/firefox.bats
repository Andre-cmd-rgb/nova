#!/usr/bin/env bats

# Firefox in Nova's look (theme/apps/web/firefox and the firefox-*.css
# templates): which profiles get it, and a real Firefox with it under a
# headless sway (firefox.py), which keeps pictures in $NOVA_SHOTS/firefox.

load ../test_helper
load helper

setup() {
  web_setup
  use_theme tokyo-night
  ROOT=$XDG_CONFIG_HOME/mozilla/firefox
  LINK=$XDG_RUNTIME_DIR/nova/firefox
}

teardown() { teardown_scratch; }

profile() { # root name: a profile as Firefox makes them, listed in profiles.ini
  local number
  mkdir -p "$1/$2"
  echo '{}' >"$1/$2/times.json"
  number=$(grep -cs '^Path' "$1/profiles.ini") || number=0
  printf '[Profile%s]\nName=%s\nIsRelative=1\nPath=%s\n\n' "$number" "$2" "$2" >>"$1/profiles.ini"
}

dressed() { # profile folder
  [ "$(readlink "$1/chrome/nova")" = "$LINK" ]
  grep -qx '@import url("nova/firefox-chrome.css");' "$1/chrome/userChrome.css"
  grep -qx '@import url("nova/firefox-content.css");' "$1/chrome/userContent.css"
  grep -qx 'user_pref("toolkit.legacyUserProfileCustomizations.stylesheets", true);' "$1/user.js"
}

@test "every profile gets the look, in both of Firefox's folders and outside them, once" {
  profile "$ROOT" one.default
  profile "$ROOT" "two with spaces"
  profile "$HOME/.mozilla/firefox" old.default
  mkdir -p "$HOME/elsewhere"
  # Made in Firefox's menu: in no list of this folder's.
  mkdir "$ROOT/made-in-menu"
  echo '{}' >"$ROOT/made-in-menu/times.json"
  printf '[Profile2]\nName=far\nIsRelative=0\nPath=%s\n' "$HOME/elsewhere" >>"$ROOT/profiles.ini"
  echo 'user_pref("mine", 1);' >"$ROOT/one.default/user.js"
  "$APPS/firefox" "$THEME"
  for folder in "$ROOT/one.default" "$ROOT/two with spaces" "$ROOT/made-in-menu" "$HOME/.mozilla/firefox/old.default" "$HOME/elsewhere"; do
    dressed "$folder"
    [ -s "$folder/chrome/nova/firefox-chrome.css" ]
  done
  grep -qx 'user_pref("mine", 1);' "$ROOT/one.default/user.js"

  before=$(find "$HOME" -printf '%p %T@\n' | sort)
  "$APPS/firefox" "$THEME"
  [ "$(find "$HOME" -printf '%p %T@\n' | sort)" = "$before" ]
}

@test "a style of the person's own stays as it is, in use or switched off" {
  profile "$ROOT" styled
  write_file "$ROOT/styled/chrome/userChrome.css" '#nav-bar { color: red }'
  profile "$ROOT" refused
  echo 'user_pref("toolkit.legacyUserProfileCustomizations.stylesheets", false);' >"$ROOT/refused/user.js"
  "$APPS/firefox" "$THEME"
  [ "$(cat "$ROOT/styled/chrome/userChrome.css")" = '#nav-bar { color: red }' ]
  [ ! -e "$ROOT/styled/user.js" ]
  [ ! -e "$ROOT/refused/chrome" ]
}

@test "links of the person's own to a style stay links, also where nothing is there yet" {
  profile "$ROOT" folder
  mkdir -p "$HOME/dotfiles/chrome"
  ln -s "$HOME/dotfiles/chrome" "$ROOT/folder/chrome"
  profile "$ROOT" file
  mkdir "$ROOT/file/chrome"
  ln -s "$HOME/not-there/userChrome.css" "$ROOT/file/chrome/userChrome.css"
  "$APPS/firefox" "$THEME"
  [ -z "$(ls -A "$HOME/dotfiles/chrome")" ]
  [ "$(readlink "$ROOT/file/chrome/userChrome.css")" = "$HOME/not-there/userChrome.css" ]
  [ ! -e "$ROOT/folder/user.js" ]
}

@test "a user.js whose last line is a comment without its end keeps Nova's line out of the comment" {
  profile "$ROOT" p
  printf 'user_pref("mine", 1);\n// mine' >"$ROOT/p/user.js"
  "$APPS/firefox" "$THEME"
  dressed "$ROOT/p"
  grep -qx '// mine' "$ROOT/p/user.js"
}

@test "a profile that cannot be changed does not stand in the way of the next" {
  profile "$ROOT" last
  mkdir -p "$SCRATCH/outside"
  printf '[Profile7]\nName=out\nIsRelative=0\nPath=%s\n[Profile8]\nName=far\nIsRelative=0\nPath=%s\n' \
    "$SCRATCH/outside" "$HOME/far" >>"$ROOT/profiles.ini"
  mkdir "$HOME/far"
  "$APPS/firefox" "$THEME"
  [ -z "$(ls -A "$SCRATCH/outside")" ]
  dressed "$HOME/far"
}

@test "a profile cut off half way is done the next time" {
  profile "$ROOT" p
  echo 'user_pref("mine", 1);' >"$ROOT/p/user.js"
  cp -r "$ROOT" "$SCRATCH/before"
  rm "$SCRATCH/bin/nova-home"
  cat >"$SCRATCH/bin/nova-home" <<SH
#!/bin/bash
[[ \$2 != */userContent.css ]] || kill -9 \$PPID
exec "$REPO_ROOT/src/install/bin/nova-home" "\$@"
SH
  chmod +x "$SCRATCH/bin/nova-home"
  run "$APPS/firefox" "$THEME"
  [ "$status" -ne 0 ]
  ln -sf "$REPO_ROOT/src/install/bin/nova-home" "$SCRATCH/bin/nova-home"
  "$APPS/firefox" "$THEME"
  dressed "$ROOT/p"
  [ "$(wc -l <"$ROOT/p/user.js")" -eq 2 ]
  nova-home restore
  diff -r "$SCRATCH/before" "$ROOT"
}

@test "what the person takes out stays out, and what they add stays in" {
  profile "$ROOT" p
  "$APPS/firefox" "$THEME"
  echo '#nav-bar { color: red }' >"$ROOT/p/chrome/userChrome.css"
  rm "$ROOT/p/chrome/nova"
  "$APPS/firefox" "$THEME"
  [ "$(cat "$ROOT/p/chrome/userChrome.css")" = '#nav-bar { color: red }' ]
  [ ! -L "$ROOT/p/chrome/nova" ]
}

@test "nova-home puts every profile back" {
  profile "$ROOT" p
  echo 'user_pref("mine", 1);' >"$ROOT/p/user.js"
  cp -r "$ROOT" "$SCRATCH/before"
  "$APPS/firefox" "$THEME"
  nova-home restore
  diff -r "$SCRATCH/before" "$ROOT"
}

@test "another desktop changes nothing, and after the session the style finds nothing" {
  profile "$ROOT" p
  XDG_CURRENT_DESKTOP=KDE "$APPS/firefox" "$THEME"
  [ ! -e "$ROOT/p/chrome" ]
  [ ! -L "$LINK" ]
  "$APPS/firefox" "$THEME"
  [ -e "$ROOT/p/chrome/nova/firefox-chrome.css" ]
  "$APPS/firefox"
  [ ! -e "$ROOT/p/chrome/nova/firefox-chrome.css" ]
  # With no Firefox there is nothing to do.
  rm -r "$ROOT"
  "$APPS/firefox" "$THEME"
}

real_firefox() { # scene
  local missing=()
  # CI's image has neither yet (ci/image/packages).
  command -v firefox >/dev/null || missing+=(firefox)
  [[ -d /usr/share/themes/adw-gtk3 ]] || missing+=(adw-gtk-theme)
  if ((${#missing[@]})); then
    [[ -n ${NOVA_STRICT_TESTS:-} ]] || skip "needs ${missing[*]}"
    sudo pacman -Sy --noconfirm --needed "${missing[@]}" >/dev/null
  fi
  profile "$ROOT" p
  "$APPS/firefox" "$THEME"
  cat >"$SCRATCH/bus.conf" <<'XML'
<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN" "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
<busconfig><type>session</type><listen>unix:tmpdir=/tmp</listen>
<policy context="default"><allow send_destination="*" eavesdrop="true"/><allow eavesdrop="true"/><allow own="*"/></policy></busconfig>
XML
  run timeout 150 dbus-run-session --config-file="$SCRATCH/bus.conf" -- python3 "$BATS_TEST_DIRNAME/firefox.py" "$1" "$THEME" "$ROOT/p"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "a real Firefox wears a dark theme, in its window and its own pages" {
  real_firefox dark
}

@test "a real Firefox wears a light theme" {
  use_theme catppuccin-latte
  real_firefox light
}

@test "a real Firefox outside the session looks as Mozilla made it" {
  export NOVA_TEST_SCRIPT=$APPS/firefox
  real_firefox plain
}

@test "a real Firefox follows Nova's GTK theme while it is open, from dark to light" {
  real_firefox live
}
