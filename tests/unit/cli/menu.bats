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

# One entry for each page nova settings opens, in its order, each opening
# its own page.
@test "the menu has an entry for every Settings page, which opens it" {
  pages=$(sed -n 's/^PAGES="\(.*\)"$/\1/p' "$REPO_ROOT/src/cli/bin/nova-settings")
  [ -n "$pages" ]
  listed=$(menu_json | jq -r 'to_entries[] | select(.key | startswith("settings.")) | "\(.key) \(.value.action)"')
  expected=$(for page in $pages; do echo "settings.$page nova-settings $page"; done)
  [ "$listed" = "$expected" ]
}

# Toggle's switches for the windows' look sit together, gaps then borders;
# an entry that runs nova-hyprland-toggle names a flag Nova ships, which
# the command copies among the toggles Hyprland loads (it refuses any
# other).
@test "Toggle has Window Gaps and Window Borders, and each Hyprland flag it names is Nova's" {
  [ "$(menu_json | jq -r 'keys_unsorted | map(select(startswith("toggle.window-"))) | join(" ")')" = "toggle.window-gaps toggle.window-borders" ]
  [ "$(menu_json | jq -r '.["toggle.window-borders"] | "\(.label)|\(.action)"')" = "Window Borders|nova-hyprland-toggle window-no-borders" ]
  flags=$(menu_json | jq -r '.[] | .action // "" | capture("^nova-hyprland-toggle (?<flag>[a-z0-9-]+)").flag')
  [ -n "$flags" ]
  for flag in $flags; do [ -f "$REPO_ROOT/data/hypr/toggles/$flag.lua" ]; done
}

# An alias is a route too (nova menu toggle theme), and the first entry that
# has it is the one opened: no alias is another entry's, nor an entry's id.
@test "no alias is used twice, nor is an entry's id" {
  taken=$(menu_json | jq -r 'keys_unsorted as $ids | [.[] | .aliases // [] | .[]]
    | (group_by(.) | map(select(length > 1) | .[0])) + map(select(. as $alias | $ids | index($alias)))
    | .[]')
  [ -z "$taken" ]
}

# A menu size with no value after it is words nova-menu-select does not
# take: a usage error, 2, before any menu opens.
@test "nova-menu-select: a size with no value is a usage error" {
  local option
  for option in --width --height --maxheight; do
    run "$REPO_ROOT/src/cli/bin/nova-menu-select" Pick one two -- "$option"
    [ "$status" -eq 2 ]
    [ "$output" = "nova-menu-select: $option needs a value" ]
  done
}
