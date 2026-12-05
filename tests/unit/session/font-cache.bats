#!/usr/bin/env bats

# Where every program of the session keeps its font cache. 10-nova puts
# Nova's fontconfig settings (data/session/fontconfig/fonts.conf) on
# FONTCONFIG_PATH, and they keep the user's cache in
# ~/.local/state/nova/fontconfig: fontconfig never reads or writes
# ~/.cache/fontconfig, where any app can write. Every program maps the
# cache's files as they are, so one an app put there could crash it or give
# it other letters. Each program here runs as uwsm starts the session's,
# with a scratch home: 10-nova as installed, sourced with IFS=':'.

load ../test_helper

setup_file() {
  export ROOT=$BATS_FILE_TMPDIR/root
  install_tree "$ROOT"
  # Two font files of two families, from the system's, each with one family
  # (no collection, no variable font's many): "<file>|<family>", a line each.
  command -v fc-list >/dev/null || return 0
  env -i HOME="$BATS_FILE_TMPDIR/picker" PATH=/usr/bin fc-list -f '%{file}|%{family[0]}\n' |
    awk -F'|' '$1 ~ /\.(ttf|otf)$/' | LC_ALL=C sort -u |
    awk -F'|' '{ n[$1]++; family[$1] = $2 } END { for (f in n) if (n[f] == 1) print f "|" family[f] }' |
    LC_ALL=C sort | awk -F'|' '!seen[$2]++' | head -n 2 >"$BATS_FILE_TMPDIR/fonts"
}

setup() {
  { command -v fc-list && command -v fc-cache; } >/dev/null || needs fontconfig
  [ "$(wc -l <"$BATS_FILE_TMPDIR/fonts")" -eq 2 ] || needs "two fonts of two families (noto-fonts)"
  IFS='|' read -r FONT_A FAMILY_A < <(sed -n 1p "$BATS_FILE_TMPDIR/fonts")
  IFS='|' read -r FONT_B FAMILY_B < <(sed -n 2p "$BATS_FILE_TMPDIR/fonts")
  setup_scratch
  export HOME=$SCRATCH/home
  FOLDER=$HOME/.local/state/nova/fontconfig
  FONTS=$HOME/.local/share/fonts
  mkdir -p "$FONTS"
  # 10-nova as installed, with the installed tree's files for the system's.
  sed -e "s|/usr/lib/nova/|$ROOT/usr/lib/nova/|g" -e "s|/usr/share/nova/fontconfig|$ROOT/usr/share/nova/fontconfig|g" \
    "$ROOT/usr/share/uwsm/env.d/10-nova" >"$SCRATCH/10-nova"
}

teardown() { teardown_scratch; }

# <command...> as a program of the session runs it: the login's environment
# with the <name=value>s before the --, then 10-nova sourced by sh as uwsm
# sources it (IFS=':').
session() { # [name=value...] -- command...
  local vars=()
  while [[ $1 != -- ]]; do
    vars+=("$1")
    shift
  done
  shift
  env -i HOME="$HOME" PATH=/usr/bin SHELL=/bin/bash LANG=C.UTF-8 XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" "${vars[@]}" \
    sh -c 'IFS=:; . "$1"; shift; exec "$@"' _ "$SCRATCH/10-nova" "$@"
}

# fontconfig's own settings, as a program out of the session has them.
own() { env -i HOME="$HOME" PATH=/usr/bin "$@"; }

# The families fontconfig, run by <command...> (session or own), gives
# $FONTS/font.ttf.
families() { # command...
  "$@" fc-list -f '%{file}|%{family[0]}\n' | awk -F'|' -v file="$FONTS/font.ttf" '$1 == file { print $2 }' | LC_ALL=C sort -u
}

@test "a program of the session keeps its font cache in ~/.local/state/nova/fontconfig, and writes nothing to ~/.cache/fontconfig" {
  cp "$FONT_A" "$FONTS/font.ttf"
  run session -- fc-match sans
  echo "$output"
  [ "$status" -eq 0 ]
  compgen -G "$FOLDER/*.cache-*" >/dev/null
  [ ! -e "$HOME/.cache/fontconfig" ]
  # A profile's FONTCONFIG_FILE or FONTCONFIG_PATH, which would have
  # fontconfig's own file read again, goes.
  rm -r "$HOME/.local/state"
  run session FONTCONFIG_FILE=/etc/fonts/fonts.conf FONTCONFIG_PATH=/etc/fonts -- fc-match sans
  [ "$status" -eq 0 ]
  compgen -G "$FOLDER/*.cache-*" >/dev/null
  [ ! -e "$HOME/.cache/fontconfig" ]
  # And out of the session, fontconfig's own settings write there, as before.
  own fc-match sans >/dev/null
  compgen -G "$HOME/.cache/fontconfig/*.cache-*" >/dev/null
}

@test "a cache an app put in ~/.cache/fontconfig is not read, where fontconfig's own settings read it" {
  local before got
  [ "$FAMILY_A" != "$FAMILY_B" ]
  cp "$FONT_A" "$FONTS/font.ttf"
  # A cache of the folder, as any app can write one, then the font changed
  # under it: the folder's time, which is all fontconfig checks a cache
  # against, stays the same. Newer than any other, it would be the one read.
  own fc-cache "$FONTS"
  before=$(stat -c %y "$FONTS")
  cat "$FONT_B" >"$FONTS/font.ttf"
  [ "$(stat -c %y "$FONTS")" = "$before" ]
  touch -d tomorrow "$HOME"/.cache/fontconfig/*.cache-*
  got=$(families own)
  [ "$got" = "$FAMILY_A" ] || { echo "fontconfig's own settings read $got, not the planted cache's $FAMILY_A"; false; }
  # The session's read the font, at the first start and at the next, from
  # their own cache.
  got=$(families session --)
  [ "$got" = "$FAMILY_B" ] || { echo "the session read $got, the planted cache's, not the font's $FAMILY_B"; false; }
  compgen -G "$FOLDER/*.cache-*" >/dev/null
  got=$(families session --)
  [ "$got" = "$FAMILY_B" ] || { echo "the session read $got the second time"; false; }
}

@test "where the folder is not there, as in a Flatpak app's sandbox, fontconfig reads its own settings and says nothing" {
  sed -i "s|$ROOT/usr/share/nova/fontconfig|$SCRATCH/sandbox/usr/share/nova/fontconfig|" "$SCRATCH/10-nova"
  run session FC_DEBUG=1024 -- fc-match sans
  echo "$output"
  [ "$status" -eq 0 ]
  [[ $output == *"Loading config file from /etc/fonts/fonts.conf"* ]]
  [[ $output != *"Fontconfig error"* && $output != *"Fontconfig warning"* ]]
}

# <file>'s settings: without its comments, blank lines, description and
# cache folders.
settings() { # file
  awk 'BEGIN { RS = "^$" } {
    while ((i = index($0, "<!--")) > 0) {
      rest = substr($0, i + 4)
      if (!(j = index(rest, "-->"))) break
      $0 = substr($0, 1, i - 1) substr(rest, j + 3)
    }
    printf "%s", $0
  }' "$1" | grep -vE '^[[:space:]]*$|<description>|<cachedir'
}

@test "Nova's fonts.conf is fontconfig's own but for its cache folders: the system's, then ~/.local/state/nova/fontconfig" {
  local nova=$ROOT/usr/share/nova/fontconfig/fonts.conf
  [[ -f /etc/fonts/fonts.conf ]] || needs fontconfig
  diff <(settings /etc/fonts/fonts.conf) <(settings "$nova") ||
    { echo "fontconfig's /etc/fonts/fonts.conf has changed: take its new lines into data/session/fontconfig/fonts.conf"; false; }
  [ "$(grep -c '<cachedir' "$nova")" -eq 2 ]
  grep -qx $'\t<cachedir>/var/cache/fontconfig</cachedir>' "$nova"
  grep -qx $'\t<cachedir>~/.local/state/nova/fontconfig</cachedir>' "$nova"
}

@test "nothing of Nova's but 10-nova sets fontconfig's settings, and no fontconfig file of Nova's but its fonts.conf names a cache folder" {
  local hits
  hits=$(cd "$REPO_ROOT" && git grep -nE 'FONTCONFIG_(FILE|PATH)' -- src data installer theme tools packaging \
    ':!*.md' ':!data/session/uwsm/10-nova' ':!data/session/fontconfig/fonts.conf' | grep -vE '^[^:]+:[0-9]+:[[:space:]]*(#|//|--|;|\*)' || true)
  [ -z "$hits" ] || { echo "$hits"; false; }
  hits=$(cd "$REPO_ROOT" && git grep -n '<cachedir' -- src data installer theme tools packaging \
    ':!*.md' ':!data/session/fontconfig/fonts.conf' || true)
  [ -z "$hits" ] || { echo "$hits"; false; }
  # The session's file sets the folder Nova's settings are installed in.
  grep -qx 'export FONTCONFIG_PATH=/usr/share/nova/fontconfig' "$ROOT/usr/share/uwsm/env.d/10-nova"
  [ -f "$ROOT/usr/share/nova/fontconfig/fonts.conf" ]
}
