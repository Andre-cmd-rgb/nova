#!/bin/bash
# Makes the table of docs/keys.md again from the keys Nova binds
# (data/hypr/keys), as `nova shortcuts` reads them on a US keyboard.
#
#   docs/keys.sh           print the page as it should be
#   docs/keys.sh --write   write it
#   docs/keys.sh --list    every key Nova binds, a line each: Super+Shift+B
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
page=$here/docs/keys.md
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

mkdir -p "$work/nova/default" "$work/state/nova/toggles/hypr"
cp -r "$here/data/hypr" "$work/nova/default/hypr"
# Dictation's key comes with its own package.
cp "$here/src/dictation/hypr.lua" "$work/nova/default/hypr/keys/dictation.lua"
echo 'hl.config({ input = { kb_layout = "us", kb_variant = "" } })' >"$work/state/nova/toggles/hypr/input-settings.lua"

env -i PATH="$PATH" HOME="$work" XDG_STATE_HOME="$work/state" NOVA_PATH="$work/nova" \
  lua "$here/src/cli/shortcuts.lua" --json >"$work/keys"
if [[ ${1:-} == --list ]]; then
  jq -r '.shortcuts[] | .defaultCaps | join("+")' "$work/keys"
  exit
fi

# A row for each thing a key does. Keys that differ by a number or a
# direction alone share one ("workspace 1 to 10"), as do two ways to do the
# same.
jq -r '
  def stem: gsub("-(left|right|up|down|[0-9]+)(?=-|$)"; "");
  def mods: .defaultCaps[:-1];
  # What the words of every description have in common, from the start.
  def common: map(split(" ")) | . as $all
    | [range(0; $all[0] | length) | . as $i | select(all(range(0; $i + 1); . as $j | $all | map(.[$j]) | unique | length == 1))] | length;
  def merged:
    if length == 1 then { keys: (.[0].defaultCaps | join("+")), does: .[0].description }
    else .[0] as $first | .[-1] as $last | ($first | mods | map(. + "+") | add // "") as $held
      | if ($first.id | test("[0-9]")) then
          { keys: "\($held)\($first.defaultCaps[-1]) … \($last.defaultCaps[-1])",
            does: ($first.description | sub("(?<n>[0-9]+)"; "\(.n) to \($last.description | capture("(?<n>[0-9]+)").n)")) }
        else (map(.description) | common) as $n
          | { keys: (if $held == "" then map(.defaultCaps[-1]) | join(", ") else $held + (map(.defaultCaps[-1]) | join(" ")) end),
              does: ($first.description | split(" ")[:$n] | join(" ")) + " " + (map(.description | split(" ")[$n:] | join(" ")) | join(", ")) }
        end
    end;
  # Neighbours for which <same> holds, together.
  def together(same): reduce .[] as $row ([]; if length > 0 and ([.[-1][-1], $row] | same) then .[-1] += [$row] else . + [[$row]] end);
  .shortcuts | together(.[0].section == .[1].section)[]
  | "## \(.[0].section)\n\n| Keys | What they do |\n|---|---|",
    (together((map(.id | stem) | unique | length == 1) and (.[0] | mods) == (.[1] | mods)) | map(merged)
      | reduce .[] as $row ([]; (map(.does) | index($row.does)) as $at
          | if $at then .[$at].keys += ", " + $row.keys else . + [$row] end)
      | .[] | "| \(.keys) | \(.does) |"),
    ""' "$work/keys" >"$work/table"
[[ -s $work/table ]]

awk -v table="$work/table" '
  /^<!-- \/keys -->$/ { while ((getline line < table) > 0) print line; inside = 0 }
  !inside
  /^<!-- keys -->$/ { inside = 1; print "" }' "$page" >"$work/page"

if [[ ${1:-} == --write ]]; then cat "$work/page" >"$page"; else cat "$work/page"; fi
