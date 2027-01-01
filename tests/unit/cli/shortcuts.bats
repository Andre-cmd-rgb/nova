#!/usr/bin/env bats

# nova shortcuts (Settings → Keyboard Shortcuts) reads the keys from the
# Hyprland config, run again by Lua: Nova's data/hypr with a scratch HOME's own
# files, and a US keyboard (the layout Settings keeps, which wins over
# /etc/vconsole.conf's). hyprctl is a stub that notes what it is asked, and
# answers `hyprctl binds -j` from $BINDS, as a running Hyprland would.

load ../test_helper

setup() {
  setup_scratch
  export HOME=$SCRATCH/home XDG_STATE_HOME=$SCRATCH/home/.local/state NOVA_PATH=$SCRATCH/nova CALLS=$SCRATCH/calls
  export XDG_RUNTIME_DIR=$SCRATCH/run HYPRLAND_INSTANCE_SIGNATURE=test BINDS=$SCRATCH/binds.json TMPDIR=$SCRATCH/tmp
  mkdir -p "$NOVA_PATH/default" "$HOME/.config/nova/hypr" "$SCRATCH/bin" "$XDG_STATE_HOME/nova/toggles/hypr" "$XDG_RUNTIME_DIR" "$TMPDIR"
  cp -r "$REPO_ROOT/data/hypr" "$NOVA_PATH/default/hypr"
  # Dictation's keys come with its own package.
  cp "$REPO_ROOT/src/dictation/hypr.lua" "$NOVA_PATH/default/hypr/keys/dictation.lua"
  ln -s "$REPO_ROOT/src/cli/shortcuts.lua" "$NOVA_PATH/shortcuts.lua"
  echo 'hl.config({ input = { kb_layout = "us", kb_variant = "" } })' >"$XDG_STATE_HOME/nova/toggles/hypr/input-settings.lua"
  : >"$CALLS"
  cat >"$SCRATCH/bin/hyprctl" <<'EOF'
#!/bin/bash
if [[ $1 == binds ]]; then cat "$BINDS" 2>/dev/null; exit; fi
echo "hyprctl $*" >>"$CALLS"
EOF
  chmod +x "$SCRATCH/bin/hyprctl"
  export PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:$PATH"
}

teardown() { teardown_scratch; }

shortcuts() { "$REPO_ROOT/src/cli/bin/nova-shortcuts" "$@"; }
file() { echo "$HOME/.config/nova/hypr/shortcuts.lua"; }

# A field of the shortcut <id> in --json: its keys, its state, its caps.
field() { # id field
  shortcuts --json | jq -r --arg id "$1" --arg field "$2" '.shortcuts[] | select(.id == $id) | .[$field] | if type == "array" then join(" + ") else . end'
}

# Every bind the config makes as Hyprland would (live ones, not in a submap),
# a line each: its keys, and "release" for a release bind. As Hyprland does,
# hl.bind stops with an error for a key it has no name for (here, NOTAKEY).
bound() {
  lua -e '
    local binds = {}
    local nothing
    nothing = setmetatable({}, { __index = function(_, k) if type(k) == "string" then return nothing end end, __call = function() return nothing end })
    local function dispatchers() return setmetatable({}, { __index = function() return dispatchers() end, __call = function() return {} end }) end
    hl = setmetatable({
      dsp = dispatchers(),
      bind = function(keys, _, opts)
        if keys:find("NOTAKEY", 1, true) then error("bind: no such key in " .. keys) end
        local entry = { keys = keys, release = opts and opts.release, live = true }
        binds[#binds + 1] = entry
        return { unbind = function() entry.live = false end }
      end,
      define_submap = function() end,
    }, { __index = function() return nothing end })
    print = function() end
    dofile(os.getenv("NOVA_PATH") .. "/default/hypr/hyprland.lua")
    for _, entry in ipairs(binds) do
      if entry.live then io.stdout:write(entry.keys, entry.release and "\trelease" or "", "\n") end
    end' </dev/null
}


@test "every shortcut of Nova's is listed with what it does, in its section, the sections in order" {
  run shortcuts --json
  [ "$status" -eq 0 ]
  [ "$(jq -r '.problem' <<<"$output")" = "" ]
  [ "$(jq -r '.changes' <<<"$output")" = false ]
  [ "$(jq -c '[.shortcuts[].section] | reduce .[] as $s ([]; if index([$s]) then . else . + [$s] end)' <<<"$output")" = \
    '["Windows","Workspaces","Apps","Screenshots and Recording","System","Dictation"]' ]
  [ "$(jq '.shortcuts | length' <<<"$output")" -ge 150 ]
  [ "$(jq '[.shortcuts[] | select((.description | length) == 0 or (.caps | length) == 0)] | length' <<<"$output")" -eq 0 ]
  [ "$(jq -r '.shortcuts[] | select(.id == "close-window") | "\(.description)|\(.caps | join(" "))|\(.state)|\(.defaultKeys)"' <<<"$output")" = \
    "Close window|Super W|default|SUPER + W" ]
  [ "$(field workspace-1 caps)" = "Super + 1" ]
  [ "$(field dismiss-all-notifications caps)" = "Super + Shift + ," ]
  [ "$(field scale-up caps)" = "Super + /" ]
  [ "$(field volume-up caps)" = "Volume Up" ]
  [ "$(field drag-window caps)" = "Super + Drag" ]
  [ "$(field drag-window mouse)" = "true" ]
  [ "$(jq '[.shortcuts[] | select(.id == "dictation")] | length' <<<"$output")" -eq 1 ]
  [ ! -e "$(file)" ]
}

# Every bind in data/hypr/keys, as Nova makes it, a line each: its keys,
# whether it has a description, whether it is made as a layer opens, and its
# id. Binds made as a layer opens (nova.bind_while_layer) are made at the end
# here, outside any section, as Hyprland makes them.
nova_binds() {
  HYPR=$NOVA_PATH/default/hypr lua -e '
    local nothing
    nothing = setmetatable({}, { __index = function(_, k) if type(k) == "string" then return nothing end end, __call = function() return nothing end })
    local function dispatchers() return setmetatable({}, { __index = function() return dispatchers() end, __call = function() return {} end }) end
    local layer, opened = false, {}
    hl = setmetatable({
      dsp = dispatchers(),
      bind = function(keys, _, opts)
        local described = type(opts.description) == "string" and opts.description ~= ""
        io.stdout:write(nova.combo(keys):upper(), "\t", described and "described" or "-", "\t", layer and "layer" or "-", "\t",
          nova.shortcuts[#nova.shortcuts] and nova.shortcuts[#nova.shortcuts].keys == keys and nova.shortcuts[#nova.shortcuts].id or "-", "\n")
        return { unbind = function() end }
      end,
      on = function(event, handler) if event == "layer.opened" then opened[#opened + 1] = handler end end,
      get_layers = function() return {} end,
    }, { __index = function() return nothing end })
    dofile(os.getenv("HYPR") .. "/lib.lua")
    for file in io.popen("ls " .. os.getenv("HYPR") .. "/keys/*.lua"):lines() do dofile(file) end
    layer = true
    nova.section(nil)
    for _, handler in ipairs(opened) do
      for _, namespace in ipairs({ "selection", "nova-dictation" }) do handler({ namespace = namespace }) end
    end
    io.stdout:write("SECTIONED\t", #nova.shortcuts, "\n")' </dev/null
}

@test "every bind in data/hypr/keys has a description and an id of its own, but a switch, the other half of a described one, and the Copilot key" {
  local binds ids missing=() keys described layer id
  binds=$(nova_binds)
  ids=$(awk -F'\t' '$2 == "described" && $3 == "-" { print $4 }' <<<"$binds")
  [ "$(wc -l <<<"$ids")" -ge 150 ]
  # One described bind to each id, each of letters, digits and dashes.
  [ -z "$(sort <<<"$ids" | uniq -d)" ]
  fails grep -vxE '[a-z0-9]+(-[a-z0-9]+)*' <<<"$ids"
  while IFS=$'\t' read -r keys described layer id; do
    [[ $keys == SECTIONED || $layer == layer || $described == described ]] && continue
    case $keys in
      SWITCH:*) continue ;;
      # The Copilot key sends SUPER + SHIFT + code:201, and is SUPER + SPACE's menu again.
      "SUPER + SHIFT + CODE:201") continue ;;
    esac
    grep -qxF "$id" <<<"$ids" || missing+=("$keys")
  done <<<"$binds"
  ((${#missing[@]} == 0)) || { printf 'no description: %s\n' "${missing[@]}" >&2; return 1; }
  # Layer binds are none of Settings'.
  [ "$(awk -F'\t' '$3 == "layer" && $2 == "described"' <<<"$binds" | wc -l)" -ge 1 ]
}

@test "every bind in data/hypr/keys is in a section of Settings, but those made as a layer opens" {
  local binds
  binds=$(nova_binds)
  [ "$(awk -F'\t' '$1 == "SECTIONED" { print $2 }' <<<"$binds")" -eq "$(awk -F'\t' '$1 != "SECTIONED" && $3 == "-"' <<<"$binds" | wc -l)" ]
  [ "$(awk -F'\t' '$3 == "layer"' <<<"$binds" | wc -l)" -ge 1 ]
}

@test "no two of Nova's shortcuts share keys: each can be set to the keys it has" {
  local id keys bad=()
  while IFS=$'\t' read -r id keys; do
    lua "$NOVA_PATH/shortcuts.lua" set "$id" "$keys" 2>/dev/null || bad+=("$id ($keys)")
  done < <(shortcuts --json | jq -r '.shortcuts[] | select(.mouse | not) | "\(.id)\t\(.keys)"')
  ((${#bad[@]} == 0)) || { printf 'clashes: %s\n' "${bad[@]}" >&2; return 1; }
  [ ! -e "$(file)" ]
}

# What is wrong with Nova's keys on <layout[:variant]> as the first layout: a
# line for two shortcuts on one key, and for a layout with no Latin letters.
on_layout() { # layout[:variant]
  local layout=${1%%:*} variant='' state
  [[ $1 != *:* ]] || variant=${1#*:}
  state=$(mktemp -d)
  mkdir -p "$state/nova/toggles/hypr"
  cat >"$state/nova/toggles/hypr/input-settings.lua" <<EOF
local first = require("default.hypr.keyboard").chosen({ "$layout" }, { "$variant" }, "")
hl.config({ input = { kb_layout = first.kb_layout, kb_variant = first.kb_variant } })
EOF
  XDG_STATE_HOME=$state lua "$NOVA_PATH/shortcuts.lua" --json | jq -r --arg on "$1" '
    ([.shortcuts[] | select(.state != "off") | { keys: (.caps | join("+")), id }] | group_by(.keys)[] | select(length > 1)
      | "\($on): \(.[0].keys) is \(map(.id) | join(" and "))"),
    (.letters // {} | select(length < 13) | "\($on): types no Latin letters, and is not in NON_LATIN (data/hypr/keyboard.lua)")'
  # One that types them all needs no US ahead of it, whose keys a password would be typed on.
  LAYOUT=$layout VARIANT=$variant lua -e 'hl = { get_config = function() end }
    local layout = os.getenv("LAYOUT")
    os.exit(dofile(os.getenv("NOVA_PATH") .. "/default/hypr/keyboard.lua").chosen({ layout }, { os.getenv("VARIANT") }, "").kb_layout == layout)' ||
    (($(xkbcli compile-keymap --layout "$layout" ${variant:+--variant "$variant"} 2>/dev/null | grep -cE '\[[[:space:]]*[a-z],[[:space:]]*[A-Z]') < 20)) ||
    echo "$1: types Latin letters, and has US put ahead of it (NON_LATIN in data/hypr/keyboard.lua)"
}

@test "on every layout Settings offers, no key does two things, and SUPER with a letter does the one it should" {
  export -f on_layout
  run xargs -P "$(nproc)" -I{} bash -c 'on_layout "$1"' _ {} < <(awk '/^!/ { kind = $2; next }
    kind == "layout" && $1 != "custom" { print $1 }
    kind == "variant" { sub(/:$/, "", $2); print $2 ":" $1 }' /usr/share/X11/xkb/rules/evdev.lst)
  [ "$status" -eq 0 ]
  [ -z "$output" ] || { sort <<<"$output"; false; }
}

@test "set: a shortcut on new keys is kept by its id, and the config binds it there" {
  run shortcuts set close-window "SUPER + q"
  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = "hyprctl reload" ]
  grep -qxF '  ["close-window"] = "SUPER + Q",' "$(file)"
  # What Hyprland would read: the keys moved, none left on the old ones.
  grep -qxF "SUPER + Q" <(bound)
  fails grep -qxF "SUPER + W" <(bound)
  [ "$(field close-window state)" = changed ]
  [ "$(field close-window caps)" = "Super + Q" ]
  [ "$(field close-window defaultCaps)" = "Super + W" ]
  [ "$(shortcuts --json | jq -r .changes)" = true ]
  # Its old keys are free for another.
  run shortcuts set float-or-tile "SUPER + W"
  [ "$status" -eq 0 ]
  [ "$(field float-or-tile keys)" = "SUPER + W" ]
  # A shortcut can be named by the keys it has now; back on the keys it
  # comes with is no change at all.
  shortcuts set "SUPER + W" "SUPER + T"
  fails grep -q '"float-or-tile"' "$(file)"
  [ "$(field float-or-tile state)" = default ]
}

@test "dictation, and both halves of Alt + Tab, go to the new keys" {
  shortcuts set dictation "SUPER + ALT + V"
  [ "$(bound | grep -c '^SUPER + ALT + V$')" -eq 1 ]
  fails grep -qE $'^SUPER \\+ D(\t|$)' <(bound)
  shortcuts set next-window "SUPER + ALT + N"
  [ "$(bound | grep -c '^SUPER + ALT + N$')" -eq 2 ]
  fails grep -qx 'ALT + TAB' <(bound)
  # The keys it comes with are its own, kept for apps or not.
  shortcuts reset next-window
  [ "$(bound | grep -c '^ALT + TAB$')" -eq 2 ]
}

@test "the first layout's letters are listed by their keys, for Settings to know the one pressed in any layout" {
  [ "$(shortcuts --json | jq -c '.letters | [length, .["24"], .["38"]]')" = '[26,"Q","A"]' ]
  echo 'hl.config({ input = { kb_layout = "fr,us", kb_variant = "," } })' >"$XDG_STATE_HOME/nova/toggles/hypr/input-settings.lua"
  [ "$(shortcuts --json | jq -c '.letters | [length, .["24"], .["38"]]')" = '[26,"A","Q"]' ]
}

@test "keys another shortcut has are refused, and the other is named" {
  run shortcuts set close-window "SUPER + K"
  [ "$status" -eq 1 ]
  [ "$output" = "nova-shortcuts: Super + K is already used for “Search keyboard shortcuts”." ]
  # The same key by its place: comma is code:59.
  run shortcuts set close-window "SUPER + SHIFT + code:59"
  [ "$status" -eq 1 ]
  [ "$output" = "nova-shortcuts: Super + Shift + , is already used for “Dismiss all notifications”." ]
  run shortcuts set close-window "super + d"
  [ "$output" = "nova-shortcuts: Super + D is already used for “Dictation (hold to speak, tap for hands-free)”." ]
  # A bind of Nova's that is none of the shortcuts: the Copilot key, whose
  # keycode a US keyboard names Touchpad Off.
  run shortcuts set close-window "SUPER + SHIFT + code:201"
  [ "$output" = "nova-shortcuts: Super + Shift + Touchpad Off is already used by Nova." ]
  [ ! -e "$(file)" ]
  [ ! -s "$CALLS" ]
}

@test "keys the user's own config has are refused, named by its description" {
  cat >"$HOME/.config/nova/hypr/bindings.lua" <<'EOF'
nova.bind("SUPER + SHIFT + R", "SSH", "foot -e ssh home")
hl.bind("SUPER + SHIFT + Y", hl.dsp.exec_cmd("true"))
EOF
  run shortcuts set close-window "SUPER + SHIFT + R"
  [ "$status" -eq 1 ]
  [ "$output" = "nova-shortcuts: Super + Shift + R is already used for “SSH” in your config." ]
  run shortcuts set close-window "SUPER + SHIFT + Y"
  [ "$output" = "nova-shortcuts: Super + Shift + Y is already used in your config." ]
  [ "$(shortcuts --json | jq -c '.yours')" = '[{"caps":["Super","Shift","R"],"description":"SSH","keys":"SUPER + SHIFT + R"}]' ]
}

@test "keys kept for typing, apps and the consoles are refused, saying why" {
  local keys
  for keys in "Q" "SHIFT + RETURN"; do
    run shortcuts set close-window "$keys"
    [ "$status" -eq 1 ]
    [ "$output" = "nova-shortcuts: Keys without Super are for typing. Add Super." ]
  done
  # Apps take Alt with a key as they take Ctrl.
  for keys in "CTRL + C" "ALT + Q" "CTRL + ALT + Q" "CTRL + SHIFT + T" "ALT + F4"; do
    run shortcuts set close-window "$keys"
    [ "$status" -eq 1 ]
    [ "$output" = "nova-shortcuts: Apps use Ctrl or Alt with a key for their own shortcuts, such as copy and paste. Add Super." ]
  done
  for keys in "CTRL + ALT + F2" "SUPER + CTRL + ALT + F12" "XF86Switch_VT_3"; do
    run shortcuts set close-window "$keys"
    [ "$status" -eq 1 ]
    [ "$output" = "nova-shortcuts: Ctrl + Alt + F1 to F12 switch to a text console." ]
  done
  run shortcuts set close-window "F5"
  [ "$output" = "nova-shortcuts: Apps use F1 to F12 for their own keys. Add Super." ]
  [ ! -e "$(file)" ]
  # A key that types nothing goes alone, and with Shift added the consoles'
  # keys are free.
  shortcuts set close-window "XF86Mail"
  shortcuts set float-or-tile "CTRL + ALT + SHIFT + F2"
  [ "$(field float-or-tile caps)" = "Shift + Ctrl + Alt + F2" ]
}

@test "keys are what Hyprland matches: a key's first symbol, or its keycode, and never a modifier" {
  run shortcuts set close-window "SUPER + exclam"
  [ "$status" -eq 1 ]
  [ "$output" = "nova-shortcuts: ! is typed with Shift or AltGr. Name the key it is on: 1." ]
  run shortcuts set close-window "SUPER + Shift_L"
  [ "$output" = "nova-shortcuts: A modifier is held with a key, and is none itself." ]
  run shortcuts set close-window "SUPER + code:50"
  [ "$output" = "nova-shortcuts: A modifier is held with a key, and is none itself." ]
  run shortcuts set close-window "SUPER + NoSuchKey"
  [ "$output" = "nova-shortcuts: The keyboard has no key NoSuchKey." ]
  run shortcuts set close-window "SUPER + code:300"
  [ "$output" = "nova-shortcuts: There is no key code:300." ]
  run shortcuts set close-window "SUPER + A + B"
  [ "$status" -eq 1 ]
  [ ! -e "$(file)" ]
  # Page_Up is Prior, as the keymap spells it, and one key with it.
  shortcuts set close-window "super + page_up"
  [ "$(field close-window keys)" = "SUPER + Prior" ]
  run shortcuts set float-or-tile "SUPER + Prior"
  [ "$output" = "nova-shortcuts: Super + Page Up is already used for “Close window”." ]
  shortcuts set float-or-tile "SUPER + code:61 + SHIFT"
  [ "$(field float-or-tile caps)" = "Super + Shift + /" ]
}

@test "the keys are read in the config's layout, model and options" {
  echo 'hl.config({ input = { kb_layout = "it,us", kb_variant = "", kb_model = "pc105", kb_options = "caps:super" } })' \
    >"$XDG_STATE_HOME/nova/toggles/hypr/input-settings.lua"
  # Super + / scales the display on the key right of the full stop, - in Italy.
  [ "$(field scale-up caps)" = "Super + -" ]
  run shortcuts set close-window "SUPER + egrave"
  [ "$status" -eq 0 ]
  # A capital and the accent's combining mark, as the key has it printed.
  [ "$(field close-window caps)" = $'Super + E\xcc\x80' ] || { field close-window caps | od -c; false; }
  run shortcuts set close-window "SUPER + slash"
  [ "$output" = "nova-shortcuts: / is typed with Shift or AltGr. Name the key it is on: 7." ]
}

@test "off: a shortcut turned off is bound nowhere, and its keys are free" {
  run shortcuts off "SUPER + SHIFT + B"
  [ "$status" -eq 0 ]
  grep -qxF '  ["browser"] = false,' "$(file)"
  fails grep -qxF "SUPER + SHIFT + B" <(bound)
  [ "$(field browser state)" = off ]
  [ "$(field browser keys)" = "" ]
  [ "$(field browser caps)" = "Super + Shift + B" ]
  shortcuts set close-window "SUPER + SHIFT + B"
  # Keys for one turned off turn it on.
  shortcuts set browser "SUPER + ALT + B"
  [ "$(field browser state)" = changed ]
}

@test "reset: a shortcut back on its keys, refused while another has them" {
  shortcuts set close-window "SUPER + Q"
  shortcuts set float-or-tile "SUPER + W"
  run shortcuts reset close-window
  [ "$status" -eq 1 ]
  [ "$output" = "nova-shortcuts: Super + W is already used for “Float or tile window”." ]
  shortcuts reset float-or-tile
  shortcuts reset close-window
  [ ! -e "$(file)" ]
  grep -qxF "SUPER + W" <(bound)
  # A shortcut as Nova has it: nothing to do.
  run shortcuts reset close-window
  [ "$status" -eq 0 ]
}

@test "reset --all puts every shortcut back" {
  shortcuts set close-window "SUPER + Q"
  shortcuts off browser
  run shortcuts reset --all
  [ "$status" -eq 0 ]
  [ ! -e "$(file)" ]
  [ "$(shortcuts --json | jq '[.shortcuts[] | select(.state != "default")] | length')" -eq 0 ]
  [ "$(grep -c '^hyprctl reload$' "$CALLS")" -eq 3 ]
}

@test "a mistake in your config is said, with its file and line, and the keys are listed and changed all the same" {
  echo 'nova.no_such_thing()' >"$HOME/.config/nova/hypr/input.lua"
  echo 'nova.bind("SUPER + SHIFT + R", "SSH", "foot -e ssh home")' >"$HOME/.config/nova/hypr/bindings.lua"
  run shortcuts --json
  [ "$status" -eq 0 ]
  jq -e '.problem | contains("nova/hypr/input.lua:1:")' <<<"$output"
  [ "$(jq -c '[.yours[].description]' <<<"$output")" = '["SSH"]' ]
  [ "$(jq '.shortcuts | length' <<<"$output")" -ge 150 ]
  run shortcuts set float-or-tile "SUPER + Y"
  [ "$status" -eq 0 ]
  # Settings' own file, after it, still sets the layout the keys are read in.
  echo 'hl.config({ input = { kb_layout = "it" } })' >"$XDG_STATE_HOME/nova/toggles/hypr/input-settings.lua"
  [ "$(field scale-up caps)" = "Super + -" ]
}

@test "from a text console: the first Hyprland running is reached" {
  shortcuts set close-window "SUPER + Q"
  unset HYPRLAND_INSTANCE_SIGNATURE XDG_RUNTIME_DIR
  run shortcuts reset --all
  [ "$status" -eq 0 ]
  [ ! -e "$(file)" ]
  [ "$(tail -1 "$CALLS")" = "hyprctl -i 0 reload" ]
  # The lock, with no runtime folder, is in one of the user's own.
  [ "$(stat -c %a "$TMPDIR/nova-$UID")" = 700 ]
}

@test "a shortcuts.lua that links elsewhere stays a link, and its target is changed" {
  mkdir "$SCRATCH/dots"
  ln -s "$SCRATCH/dots/shortcuts.lua" "$(file)"
  shortcuts set close-window "SUPER + Q"
  [ -L "$(file)" ]
  grep -qxF '  ["close-window"] = "SUPER + Q",' "$SCRATCH/dots/shortcuts.lua"
  shortcuts reset --all
  [ -L "$(file)" ]
  fails grep -q '"close-window"' "$SCRATCH/dots/shortcuts.lua"
  [ "$(field close-window state)" = default ]
}

@test "a change that cannot be written is said, and changes nothing" {
  chmod a-w "$HOME/.config/nova/hypr"
  run shortcuts set close-window "SUPER + Q"
  chmod u+w "$HOME/.config/nova/hypr"
  [ "$status" -eq 1 ]
  [[ $output == "nova-shortcuts: "*"shortcuts.lua.new"* ]]
  [ ! -e "$(file)" ]
}

@test "a file of changes with a mistake changes nothing, is said, and only reset --all replaces it" {
  echo 'return { ["close-window"] = ' >"$(file)"
  [ "$(field close-window state)" = default ]
  grep -qxF "SUPER + W" <(bound)
  shortcuts --json | jq -e '.problem | contains("has a mistake in it")'
  run shortcuts
  [ "$status" -eq 0 ]
  [[ ${lines[0]} == "nova-shortcuts: "*"has a mistake in it"* ]]
  run shortcuts set float-or-tile "SUPER + Y"
  [ "$status" -eq 1 ]
  [[ $output == "nova-shortcuts: "*"has a mistake in it"* ]]
  [ "$(cat "$(file)")" = 'return { ["close-window"] = ' ]
  shortcuts reset --all
  [ ! -e "$(file)" ]
  # Nothing in it can be called but strings' own methods: the file is data.
  echo 'os.execute("touch '"$SCRATCH"'/ran") return {}' >"$(file)"
  bound >/dev/null
  shortcuts --json >/dev/null
  [ ! -e "$SCRATCH/ran" ]
}

@test "keys Hyprland would not take leave the shortcut on its own keys" {
  printf 'return { ["close-window"] = "SUPER + NOTAKEY", ["float-or-tile"] = 7, ["no-such-id"] = false }\n' >"$(file)"
  grep -qxF "SUPER + W" <(bound)
  fails grep -q NOTAKEY <(bound)
  grep -qxF "SUPER + T" <(bound)
}

@test "a shortcut whose keys the running Hyprland does not have is marked" {
  shortcuts set close-window "SUPER + Q"
  # Hyprland's binds, as `hyprctl binds -j` gives them: Super + W where it
  # took the keys it comes with, Super + T, and Super + / by its keycode.
  printf '%s\n' '[{"modmask":64,"submap":"","key":"W","keycode":0},{"modmask":64,"submap":"","key":"t","keycode":0},' \
    '{"modmask":64,"submap":"","key":"","keycode":61},{"modmask":65,"submap":"","key":"Return","keycode":0}]' >"$BINDS"
  [ "$(field close-window taken)" = false ]
  [ "$(field float-or-tile taken)" = true ]
  [ "$(field scale-up taken)" = true ]
  [ "$(field browser-return taken)" = true ]
  # Turned off is not to be taken.
  shortcuts off float-or-tile
  [ "$(field float-or-tile taken)" = true ]
  # No Hyprland to ask: nothing is marked.
  rm "$BINDS"
  [ "$(shortcuts --json | jq '[.shortcuts[] | select(.taken | not)] | length')" -eq 0 ]
}

@test "a shortcut done with the mouse is turned off, never given keys" {
  run shortcuts set drag-window "SUPER + M"
  [ "$status" -eq 1 ]
  [ "$output" = "nova-shortcuts: “Move window” is done with the mouse: it can be turned off, not given keys." ]
  shortcuts off drag-window
  fails grep -qxF "SUPER + mouse:272" <(bound)
}

@test "one of Nova's that your config unbinds is said to be, and can be named by the keys it comes with" {
  printf 'hl.unbind("SUPER + space")\nnova.bind("SUPER + SPACE", "Launcher", "fuzzel")\n' >"$HOME/.config/nova/hypr/bindings.lua"
  [ "$(field nova-menu state)" = removed ]
  run shortcuts set "super+space" "SUPER + M"
  [ "$status" -eq 0 ]
  [ "$(field nova-menu state)" = changed ]
  run shortcuts set "SUPER + Nothing" "SUPER + M"
  [ "$status" -eq 1 ]
  [ "$output" = "nova-shortcuts: Nova has no shortcut SUPER + Nothing." ]
}

@test "the list as text, by section, with each one's id, and nothing for a missing config" {
  shortcuts set close-window "SUPER + Q"
  run shortcuts
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p <<<"$output")" = "Windows" ]
  grep -qxE '  Super \+ Q +Close window \(was Super \+ W\) +close-window' <<<"$output"
  grep -qxE '  Super \+ Shift \+ B +Browser +browser' <<<"$output"
  grep -qx 'System' <<<"$output"
  rm -r "${NOVA_PATH:?}/default/hypr"
  run shortcuts --json
  [ "$status" -eq 0 ]
  jq -e '(.shortcuts | length) == 0 and (.problem | contains("no Hyprland config"))' <<<"$output"
  run shortcuts set close-window "SUPER + Q"
  [ "$status" -eq 1 ]
}

@test "an unknown verb, or a word too few or too many, says how it is used" {
  local words
  for words in "frobnicate" "set" "set close-window" "off" "reset" "--json extra" "off close-window extra"; do
    # shellcheck disable=SC2086 # the words, split
    run shortcuts $words
    [ "$status" -eq 2 ]
    [ "$output" = "Usage: nova-shortcuts [--json | set <id> <keys> | off <id> | reset <id> | reset --all]" ]
  done
  [ ! -s "$CALLS" ]
  run shortcuts --help
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "Usage: nova-shortcuts [--json | set <id> <keys> | off <id> | reset <id> | reset --all]" ]
  [[ $output == *"nova shortcuts reset --all"* ]]
}
