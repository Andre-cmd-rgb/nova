#!/usr/bin/env bats

# The keys Hyprland hands to the shell as global shortcuts (nova:<name>). A
# name bound in data/hypr/keys that the shell does not register is a key that
# does nothing, and Hyprland says so nowhere.

load ../test_helper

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

@test "every key bound to the shell is a shortcut the shell registers, once" {
  local unknown
  [ "$(bound | wc -l)" -gt 40 ]
  unknown=$(comm -23 <(bound) <(registered | sort -u))
  [ -z "$unknown" ] || { echo "not registered: $unknown"; false; }
  [ -z "$(registered | sort | uniq -d)" ]
}

# A held key is the shell's to repeat: a shortcut Hyprland repeated too would
# step twice.
@test "the volume, brightness and keyboard light keys go to the shell, and Hyprland repeats none of them" {
  local keys
  keys=$(binds | grep -E '^(ALT \+ )?XF86(Audio(RaiseVolume|LowerVolume|Mute)|MonBrightness(Up|Down)|KbdBrightness(Up|Down)|KbdLightOnOff)	')
  [ "$(wc -l <<<"$keys")" -ge 11 ]
  [ -z "$(cut -f2 <<<"$keys" | grep -v '^nova:')" ]
  [ -z "$(cut -f3 <<<"$keys" | grep repeating)" ]
}

@test "every media key works on the lock screen" {
  [ "$(binds media.lua | wc -l)" -gt 22 ]
  [ -z "$(binds media.lua | cut -f3 | grep -vx locked)" ]
}

# What hands from Windows press when something is stuck.
@test "Ctrl+Alt+Delete opens the System menu, and no key closes every window" {
  binds | cut -f1,2 | grep -qxF $'CTRL + ALT + DELETE\tnova:menu-system'
  fails grep -rn 'get_windows\|window-close-all' "$REPO_ROOT"/data/hypr/keys
}

@test "a laptop's other Fn keys do something: the star, displays, Wi-Fi, notifications and screenshot" {
  local key keys
  keys=$(binds | cut -f1)
  for key in XF86Favorites XF86Display XF86WLAN XF86RFKill XF86NotificationCenter XF86SelectiveScreenshot; do
    grep -qx "$key" <<<"$keys" || { echo "nothing on $key"; false; }
  done
}
