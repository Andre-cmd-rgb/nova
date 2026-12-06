#!/usr/bin/env bats

# The keys Hyprland hands to the shell as global shortcuts (nova:<name>): the
# volume, brightness and keyboard backlight keys (the shell's nova.keys
# service), and the menus, panels, notifications and media player
# (src/shell/services/ShellKeys.qml). A name bound in data/hypr/keys that the
# shell does not register is a key that does nothing, and Hyprland says so
# nowhere. Each of the second kind ran a command before, which asked the
# shell the same over IPC: tests/qml/stubs/shell-keys.tsv lists them, with
# the call, which tests/qml/shell-keys-test.qml checks the shortcut makes.
#
# And the window keys that are Lua of Hyprland's own (nova.actions in
# data/hypr/keys/windows.lua) send Hyprland what their
# nova-hyprland-window-* script sent it, step for step.

load ../test_helper

TABLE=$REPO_ROOT/tests/qml/stubs/shell-keys.tsv

# nova-shell, built once for the test that runs the old commands, as
# tests/unit/cli/shell-ipc.bats builds it.
setup_file() {
  if command -v cargo >/dev/null; then
    (cd "$REPO_ROOT" && cargo build --quiet --package nova-shell-ipc)
  fi
}

setup() { setup_scratch; }
teardown() { teardown_scratch; }

# Every bind data/hypr/keys/<file> makes (all of them: *.lua), one per
# line: keys, then what it runs (nova:<name> for a global shortcut, the
# command, or "function"), then its options.
binds() { # [file]
  HYPR=$REPO_ROOT/data/hypr FILES=${1:-*.lua} lua -e '
    local anything
    anything = setmetatable({}, { __index = function() return anything end, __call = function() return {} end })
    hl = setmetatable({
      dsp = setmetatable({
        global = function(name) return { global = name } end,
        exec_cmd = function(command) return { command = command } end,
      }, { __index = function() return anything end }),
      bind = function(keys, dispatcher, opts)
        local options = {}
        for key in pairs(opts) do if key ~= "description" then options[#options + 1] = key end end
        table.sort(options)
        local action = type(dispatcher) == "function" and "function"
          or type(dispatcher) == "table" and (rawget(dispatcher, "global") or rawget(dispatcher, "command")) or "?"
        print(keys .. "\t" .. action .. "\t" .. table.concat(options, ","))
        return anything
      end,
    }, { __index = function() return anything end })
    dofile(os.getenv("HYPR") .. "/lib.lua")
    for file in io.popen("ls " .. os.getenv("HYPR") .. "/keys/" .. os.getenv("FILES")):lines() do dofile(file) end' </dev/null
}

# The global shortcuts the keys send: those bound, and those a key's Lua
# sends by name (capture.lua's nova:screenshot).
bound() {
  {
    binds | cut -f2 | sed -n 's/^nova://p'
    grep -ho 'hl\.dsp\.global("nova:[^"]*")' "$REPO_ROOT"/data/hypr/keys/*.lua | sed 's/.*nova:\([^"]*\).*/\1/'
  } | sort -u
}

# The names the shell registers with appid "nova", a line each: a
# GlobalShortcut { } over several lines, and a kind of one a file makes
# (component Menu: GlobalShortcut { ... appid: "nova" ... }) on one line,
# Menu { name: "menu-root"; ... }.
registered() {
  find "$REPO_ROOT/src/shell" -name '*.qml' -print0 | sort -z | xargs -0 awk '
    function quoted(line, key) {
      if (!match(line, key ": \"[^\"]*\"")) return ""
      line = substr(line, RSTART, RLENGTH); sub(/^[^"]*"/, "", line); sub(/"$/, "", line)
      return line
    }
    FNR == 1 { split("", nova); kind = ""; inside = 0 }
    /^ *component [A-Za-z]+: GlobalShortcut \{/ { kind = $2; sub(/:$/, "", kind); next }
    kind != "" { if (/appid: "nova"/) nova[kind] = 1; if (/^  \}/) kind = ""; next }
    /^ *[A-Z][A-Za-z]* \{.*\} *,? *$/ {
      if (($1 == "GlobalShortcut" && /appid: "nova"/) || ($1 in nova)) print quoted($0, "name")
      next
    }
    /^ *GlobalShortcut \{ *$/ { indent = $0; sub(/[^ ].*/, "", indent); inside = 1; name = ""; ok = 0; next }
    inside && name == "" { name = quoted($0, "name") }
    inside && /appid: "nova"/ { ok = 1 }
    inside && $0 ~ "^" indent "}" { if (ok) print name; inside = 0 }'
}

# The table, without its comments: name, keys, command, call.
table() { grep -v '^#' "$TABLE"; }

@test "every key bound to the shell is a shortcut the shell registers, once" {
  [ "$(bound | wc -l)" -eq 45 ]
  [ "$(bound)" = "$(registered | sort -u)" ]
  [ -z "$(registered | sort | uniq -d)" ]
}

@test "the menu, panel, notification and media keys are global shortcuts, on the keys they had" {
  local name keys command call does key wrong=() count=0
  while IFS=$'\t' read -r name keys command call does; do
    while IFS= read -r key; do
      count=$((count + 1))
      [ "$(binds | awk -F'\t' -v k="$key" '$1 == k { print $2 }')" = "nova:$name" ] || wrong+=("$key: not nova:$name")
    done < <(sed 's/; /\n/g' <<<"$keys")
  done < <(table)
  [ "$count" -eq 35 ]
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
}

# (capture.lua's SUPER + CTRL + C and clipboard.lua's SUPER + CTRL + V still
# do, for now.)
@test "no desktop or media key starts a process to ask the shell what a global shortcut asks it" {
  local commands
  commands=$(table | cut -f3)
  [ -z "$(binds | cut -f2 | grep -Fx -f <(printf '%s\n' "$commands" 'nova-menu toggle root'))" ]
  fails grep -E '^(nova-menu toggle|nova-shell (-q )?(shell (toggle|togglePanelAt)|notifications|media) )' \
    <({ binds desktop.lua; binds media.lua; } | cut -f2)
}

# ShellKeys.qml's shortcuts, a line each, each pressed as its name says
# (keys.press(name)): tests/qml/shell-keys-test.qml presses each so.
@test "each of the shell's own shortcuts does what its name says" {
  local file=$REPO_ROOT/src/shell/services/ShellKeys.qml
  [ "$(grep -c '^    GlobalShortcut {' "$file")" -eq 30 ]
  [ "$(grep -c '^    GlobalShortcut { appid: "nova"; name: "[a-z0-9-]*"; description: "[^"]*"; onPressed: keys.press(name) },\?$' "$file")" -eq 30 ]
  [ "$(table | cut -f1 | sort)" = "$(grep -o '^    GlobalShortcut { appid: "nova"; name: "[^"]*"' "$file" | sed 's/.*name: "//; s/"$//' | sort)" ]
}

# What a command's call did in the shell: the shell's IPC handler passes
# toggle and togglePanelAt on to the shell's own; a service's handler calls
# the service's function, as the table's last column says.
@test "each of those calls did in the shell what its shortcut does" {
  local name keys command call does target verb words method line expected wrong=()
  while IFS=$'\t' read -r name keys command call does; do
    read -r target verb _ <<<"$call"
    if [[ $target == shell ]]; then
      [ "$does" = "$call" ] || wrong+=("$name: $does, not $call")
      line=$(awk -v verb="$verb" '/^  IpcHandler \{/ {inside = 1} inside && $0 ~ "^    function " verb "\\(" {getline; print; exit}' \
        "$REPO_ROOT/src/shell/shell.qml")
      [[ $line == *"nova.$verb("* ]] || wrong+=("$name: the shell's IPC $verb is not the shell's own ($line)")
      continue
    fi
    read -r -a words <<<"$does"
    method=${words[1]}
    expected=".$method("
    local args=() arg
    for arg in "${words[@]:2}"; do [[ $arg =~ ^[0-9]+$ ]] && args+=("$arg") || args+=("\"$arg\""); done
    expected+=$(IFS=,; echo "${args[*]}" | sed 's/,/, /g')")"
    line=$(grep -rl --include=Service.qml "target: \"$target\"" "$REPO_ROOT/src/shell/plugins" |
      xargs grep -h -A1 -E "^ *function $verb\(\): ")
    [[ $line == *"$expected"* ]] || wrong+=("$name: $target $verb does not call $expected (${line:-no such handler})")
  done < <(table)
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
}

# The command, as Hyprland ran it, with nova-shell sending its call through
# `qs ipc` (NOVA_SHELL_IPC_CLIENT=qs), and qs a stub that writes it down.
@test "each of those commands made the call its shortcut makes" {
  local built=${CARGO_TARGET_DIR:-$REPO_ROOT/target}/debug/nova-shell
  [[ -x $built ]] || needs "cargo, to build nova-shell"
  mkdir -p "$SCRATCH/bin" "$SCRATCH/nova/shell"
  ln -s "$built" "$SCRATCH/bin/nova-shell"
  : >"$SCRATCH/nova/shell/shell.qml"
  printf '#!/bin/bash\nargs="$*"\nprintf "%%s\\n" "${args#*call -- }" >>"$CALLS"\n' >"$SCRATCH/bin/qs"
  chmod +x "$SCRATCH/bin/qs"
  local name keys command call does made wrong=() count=0
  while IFS=$'\t' read -r name keys command call does; do
    count=$((count + 1))
    : >"$SCRATCH/calls"
    CALLS=$SCRATCH/calls NOVA_PATH=$SCRATCH/nova WAYLAND_DISPLAY=wayland-1 NOVA_SHELL_IPC_CLIENT=qs \
      PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:/usr/bin" /bin/sh -c "$command" >/dev/null 2>&1 || true
    made=$(cat "$SCRATCH/calls")
    [ "$made" = "$call" ] || wrong+=("$command: $made, not $call")
  done < <(table)
  [ "$count" -eq 30 ]
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
}

# Volume up, down and mute, brightness up and down, each with Alt, and
# brightness all the way with Shift, and the keyboard backlight's three;
# Shift + Mute switches the output, a command of its own.
shell_keys() {
  binds | grep -E '^((ALT|SHIFT) \+ )?XF86(Audio(RaiseVolume|LowerVolume)|AudioMute|MonBrightness(Up|Down)|KbdBrightness(Up|Down)|KbdLightOnOff)	' |
    grep -v '^SHIFT + XF86AudioMute	'
}

@test "the volume and brightness keys go to the shell, and Hyprland repeats none of them" {
  [ "$(shell_keys | wc -l)" -eq 14 ]
  [ -z "$(shell_keys | cut -f2 | grep -v '^nova:')" ]
  [ -z "$(shell_keys | cut -f3 | grep repeating)" ]
}

@test "every media key works on the lock screen" {
  local all
  all=$(binds media.lua | wc -l)
  [ "$all" -gt 22 ]
  [ "$(binds media.lua | cut -f3 | grep -cx locked)" -eq "$all" ]
}

# ----------------------------------------------------------- window keys

# One window key's steps, as the Lua sends them and as its script did, both
# written the same way: each dispatcher as the expression that makes it, its
# fields in order, a window as "address:<address>". A scenario is the
# focused window (address, pinned, the fullscreen state it is told, whether
# it is mapped; none for none), the windows (addresses), and a step Hyprland
# refuses (its number, and error or warning).
dispatchers_lua='
  local Window = {}
  local function literal(value)
    if type(value) == "string" then return string.format("%q", value) end
    if type(value) ~= "table" then return tostring(value) end
    if getmetatable(value) == Window then return string.format("%q", "address:" .. value.address) end
    local fields = {}
    for key in pairs(value) do fields[#fields + 1] = key end
    table.sort(fields)
    for index, key in ipairs(fields) do fields[index] = key .. " = " .. literal(value[key]) end
    return "{ " .. table.concat(fields, ", ") .. " }"
  end
  local function dispatchers(path)
    return setmetatable({}, {
      __index = function(_, name) return dispatchers(path .. "." .. name) end,
      __call = function(_, args) return { expression = path .. "(" .. literal(args) .. ")" } end,
    })
  end
  dsp = dispatchers("hl.dsp")
  function window(fields) return setmetatable(fields, Window) end
'

# The Lua's steps: nova.actions.<name>() under a stand-in hl.
lua_steps() { # action
  HYPR=$REPO_ROOT/data/hypr ACTION=$1 lua -e "$dispatchers_lua"'
    local active, windows, refuse, level = os.getenv("ACTIVE") or "", {}, tonumber(os.getenv("REFUSE") or ""), os.getenv("LEVEL")
    for address in (os.getenv("WINDOWS") or ""):gmatch("%S+") do windows[#windows + 1] = window({ address = address, mapped = true }) end
    local steps = 0
    hl = setmetatable({
      dsp = dsp,
      bind = function() return {} end,
      get_windows = function() return windows end,
      get_active_window = function()
        if active == "" then return nil end
        local address, pinned, told, mapped = active:match("(%S+) (%S+) (%S+) (%S+)")
        return window({ address = address, pinned = pinned == "true", fullscreen_client = tonumber(told), mapped = mapped == "true" })
      end,
      dispatch = function(step)
        steps = steps + 1
        print(step.expression)
        if steps == refuse then return { ok = false, level = level, error = "no" } end
        return { ok = true }
      end,
    }, { __index = function() return function() return {} end end })
    dofile(os.getenv("HYPR") .. "/lib.lua")
    dofile(os.getenv("HYPR") .. "/keys/windows.lua")
    nova.actions[os.getenv("ACTION")]()' </dev/null
}

# The script's steps: nova-hyprland-window-<name>, as Hyprland ran it, with
# hyprctl a stub that answers from the scenario as Hyprland 0.57 does
# (`activewindow -j` is {} for a window not mapped, and a refused step says
# "error:" and fails, or says "warning:" and does not; a dispatcher by its
# old name is not Lua, and fails), then each step it was sent written as
# the Lua's are.
script_steps() { # script
  local dir
  dir=$(mktemp -d "$SCRATCH/script.XXXXXX")
  mkdir "$dir/bin"
  cat >"$dir/bin/hyprctl" <<'STUB'
#!/bin/bash
case "$1 $2" in
  "activewindow -j")
    read -r address pinned told mapped <<<"$ACTIVE"
    if [[ -n $ACTIVE && $mapped == true ]]; then
      printf '{"address":"%s","pinned":%s,"fullscreenClient":%s}\n' "$address" "$pinned" "$told"
    else
      echo '{}'
    fi ;;
  "clients -j")
    printf '['; sep=''; for address in $WINDOWS; do printf '%s{"address":"%s"}' "$sep" "$address"; sep=,; done; echo ']' ;;
  dispatch*)
    [[ $2 == *"("* ]] || { echo "error: not Lua"; exit 7; }
    echo "$2" >>"$STEPS"
    count=$(wc -l <"$STEPS")
    if [[ $count == "${REFUSE:-}" ]]; then echo "$LEVEL: no"; [[ $LEVEL == warning ]] || exit 7; exit 0; fi
    echo ok ;;
  *) exit 1 ;;
esac
STUB
  chmod +x "$dir/bin/hyprctl"
  : >"$dir/steps"
  STEPS=$dir/steps PATH="$dir/bin:/usr/bin" /bin/sh -c "$REPO_ROOT/src/cli/bin/nova-hyprland-window-$1" >/dev/null 2>&1 || true
  [ -s "$dir/steps" ] || return 0
  STEPS=$dir/steps lua -e "$dispatchers_lua"'
    hl = { dsp = dsp }
    for line in io.lines(os.getenv("STEPS")) do print(load("return " .. line)().expression) end' </dev/null 2>&1
}

# The same steps from both, in every scenario.
alike() { # action script
  local scenario lua script wrong=() ACTIVE WINDOWS REFUSE LEVEL
  for scenario in "${SCENARIOS[@]}"; do
    eval "$scenario"
    export ACTIVE WINDOWS REFUSE LEVEL
    lua=$(lua_steps "$1")
    script=$(script_steps "$2")
    [ "$lua" = "$script" ] || wrong+=("[$scenario] Lua: ${lua:-nothing} | script: ${script:-nothing}")
  done
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
}

SCENARIOS=(
  'ACTIVE="" WINDOWS="" REFUSE="" LEVEL=""'                                       # nothing focused, no window
  'ACTIVE="0xa1 false 0 true" WINDOWS="0xa1" REFUSE="" LEVEL=""'                  # a tiled or floating window
  'ACTIVE="0xa1 true 0 true" WINDOWS="0xa1 0xb2" REFUSE="" LEVEL=""'              # the one popped
  'ACTIVE="0xa1 false 2 true" WINDOWS="0xa1 0xb2 0xc3" REFUSE="" LEVEL=""'        # told it is fullscreen
  'ACTIVE="0xa1 false 1 true" WINDOWS="0xa1" REFUSE="" LEVEL=""'                  # maximized
  'ACTIVE="0xa1 false 0 false" WINDOWS="0xb2" REFUSE="" LEVEL=""'                 # focused, but not mapped
  'ACTIVE="0xa1 false 0 true" WINDOWS="0xa1" REFUSE="2" LEVEL="error"'            # a step refused
  'ACTIVE="0xa1 false 0 true" WINDOWS="0xa1" REFUSE="4" LEVEL="warning"'          # a step warned about (pin)
  'ACTIVE="0xa1 true 0 true" WINDOWS="0xa1" REFUSE="1" LEVEL="error"'             # the first step back refused
)

@test "the window keys run Lua of Hyprland's own, no script" {
  [ "$(binds | awk -F'\t' '$1 == "SUPER + O" || $1 == "CTRL + ALT + DELETE" || $1 == "SUPER + CTRL + F" || $1 == "SUPER + BACKSPACE" { print $2 }')" = $'function\nfunction\nfunction\nfunction' ]
  fails grep -E '^nova-hyprland-window-(pop|close-all|transparency-toggle|tiled-fullscreen-toggle)$' <(binds | cut -f2)
}

@test "SUPER + O sends what nova-hyprland-window-pop sent" {
  alike window_pop pop
  [ "$(ACTIVE="0xa1 false 0 true" lua_steps window_pop | wc -l)" -eq 6 ]
  [ "$(ACTIVE="0xa1 true 0 true" lua_steps window_pop | wc -l)" -eq 3 ]
}

@test "CTRL + ALT + DELETE sends what nova-hyprland-window-close-all sent" {
  alike window_close_all close-all
  [ "$(WINDOWS="0xa1 0xb2 0xc3" lua_steps window_close_all | tail -n 1)" = 'hl.dsp.focus({ workspace = "1" })' ]
}

@test "SUPER + CTRL + F sends what nova-hyprland-window-tiled-fullscreen-toggle sent" {
  alike window_tiled_fullscreen_toggle tiled-fullscreen-toggle
  [ "$(ACTIVE="0xa1 false 2 true" lua_steps window_tiled_fullscreen_toggle)" = 'hl.dsp.window.fullscreen_state({ client = 0, internal = 0 })' ]
}

@test "SUPER + BACKSPACE sends what nova-hyprland-window-transparency-toggle sent" {
  alike window_transparency_toggle transparency-toggle
  [ -z "$(ACTIVE="" lua_steps window_transparency_toggle)" ]
}
