#!/usr/bin/env bats

# The default menu: every entry has an icon. Nerd Font glyphs in U+E000-U+F8FF
# are easy to lose when the file is rewritten, and an empty one only shows as
# a gap in the menu. A search finds every Settings page, and no route is
# taken twice.

load ../test_helper

@test "every menu entry has an icon" {
  run grep -n '"icon":""' "$REPO_ROOT/data/defaults/menu.jsonc"
  [[ $status -eq 1 ]] || { echo "$output"; false; }
  grep -q '"icon":' "$REPO_ROOT/data/defaults/menu.jsonc"
}

# The default menu as JSON: its comments, which are whole lines, and the
# comma before its closing brace out.
menu_json() {
  sed -E '/^\s*\/\//d' "$REPO_ROOT/data/defaults/menu.jsonc" | tr '\n' ' ' | sed -E 's/,\s*\}/}/g'
}

# One entry for each page nova settings opens, in its order, each opening its
# own page; once Settings lists its pages itself, the menu reads that instead.
@test "the menu has an entry for every Settings page, which opens it" {
  [ ! -e "$REPO_ROOT/src/shell/plugins/settings/pages.json" ] || skip "Settings lists its own pages"
  pages=$(sed -n 's/^PAGES="\(.*\)"$/\1/p' "$REPO_ROOT/src/cli/bin/nova-settings")
  [ -n "$pages" ]
  listed=$(menu_json | jq -r 'to_entries[] | select(.key | startswith("settings.")) | "\(.key) \(.value.action)"')
  expected=$(for page in $pages; do echo "settings.$page nova-settings $page"; done)
  [ "$listed" = "$expected" ]
}

# A command that went leaves its entry doing nothing, without a word.
@test "every command of Nova's in the menu is there" {
  local command missing=''
  while read -r command; do
    compgen -G "$REPO_ROOT/*/*/$command" >/dev/null || [[ -e $REPO_ROOT/src/cli/bin/$command ]] || grep -rqsE "^name = \"$command\"" "$REPO_ROOT"/src/*/Cargo.toml "$REPO_ROOT"/src/*/*/Cargo.toml || missing+=" $command"
  done < <(menu_json | jq -r '.[] | .action, .when, .checked | strings' | grep -oE '\bnova-[a-z-]+' | sort -u)
  [ "$missing" = "" ]
}

# An alias is a route too (nova menu toggle theme), and the first entry that
# has it is the one opened: no alias is another entry's, nor an entry's id.
@test "no alias is used twice, nor is an entry's id" {
  taken=$(menu_json | jq -r 'keys_unsorted as $ids | [.[] | .aliases // [] | .[]]
    | (group_by(.) | map(select(length > 1) | .[0])) + map(select(. as $alias | $ids | index($alias)))
    | .[]')
  [ -z "$taken" ]
}

# The chooser, nova-menu-select, with a shell that is a stub: it writes down what
# it is asked to show, and answers with $SCRATCH/pick.
chooser() {
  setup_scratch
  mkdir -p "$SCRATCH/bin"
  printf '#!/bin/bash\nprintf "%%s\\n" "$4" >"%s/payload"\ncat "%s/pick" >"$(jq -r .reply <<<"$4")" &\n' "$SCRATCH" "$SCRATCH" >"$SCRATCH/bin/nova-shell"
  printf '#!/bin/bash\n[[ -e %s/shell-runs ]]\n' "$SCRATCH" >"$SCRATCH/bin/nova-session-pgrep"
  chmod +x "$SCRATCH"/bin/*
  export PATH="$SCRATCH/bin:$PATH" TMPDIR=$SCRATCH
}
teardown() { [[ -z ${SCRATCH:-} ]] || teardown_scratch; }
choose() { "$REPO_ROOT/src/cli/bin/nova-menu-select" "$@"; }

@test "nova-menu-select shows the options and prints the one picked" {
  chooser
  printf 'two\tits line\n' >"$SCRATCH/pick"
  run choose Pick one $'G\ttwo\tits line' --not-an-option -- --width 300 --height 200
  [ "$status" -eq 0 ]
  [ "$output" = $'two\tits line' ]
  [ "$(jq -c 'del(.reply)' "$SCRATCH/payload")" = '{"mode":"select","prompt":"Pick","options":["one","G\ttwo\tits line","--not-an-option"],"width":300,"maxHeight":200}' ]
  # From stdin, and nothing of it left behind.
  run choose Pick < <(printf 'a\nb c\n')
  [ "$(jq -c .options "$SCRATCH/payload")" = '["a","b c"]' ]
  [ -z "$(find "$SCRATCH" -maxdepth 1 -name 'tmp.*')" ]
}

@test "nova-menu-select ends with 1 when nothing is picked, or when the shell is gone" {
  chooser
  echo >"$SCRATCH/pick"
  run choose Pick one
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  # It never answers: looked for after a few seconds, it is not there.
  : >"$SCRATCH/pick"
  run timeout 20 "$REPO_ROOT/src/cli/bin/nova-menu-select" Pick one
  [ "$status" -eq 1 ]
}

@test "nova-menu-select: a size with no number is a usage error" {
  local option
  for option in --width --height --maxheight; do
    run choose Pick one two -- "$option"
    [ "$status" -eq 2 ]
    [ "$output" = "nova-menu-select: $option needs a number of pixels" ]
  done
}
