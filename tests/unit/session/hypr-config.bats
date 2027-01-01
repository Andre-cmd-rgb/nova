#!/usr/bin/env bats

# Nova's Hyprland config loader (data/hypr): bootstrap.lua, lib.lua and
# toggles.lua, against a stand-in for Hyprland's Lua API that prints what the
# config asks for.

load ../test_helper

setup() {
  setup_scratch
  mkdir -p "$SCRATCH/nova/default" "$SCRATCH/home/.config/nova/hypr"
  ln -s "$REPO_ROOT/data/hypr" "$SCRATCH/nova/default/hypr"
  TOGGLES=$SCRATCH/home/.local/state/nova/toggles/hypr
  LAYOUTS=$SCRATCH/home/.local/state/nova/workspace-layouts
}

teardown() { teardown_scratch; }

# Runs a Lua chunk after a stand-in hl that prints each call.
hypr() { # lua
  HOME=$SCRATCH/home NOVA_PATH=$SCRATCH/nova lua -e '
    local function show(v)
      if type(v) ~= "table" then return tostring(v) end
      local keys = {}
      for k in pairs(v) do keys[#keys + 1] = k end
      table.sort(keys)
      local parts = {}
      for _, k in ipairs(keys) do parts[#parts + 1] = k .. "=" .. show(v[k]) end
      return "{" .. table.concat(parts, ",") .. "}"
    end
    hl = setmetatable({}, { __index = function(_, name)
      return function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[#parts + 1] = show((select(i, ...))) end
        print(name .. " " .. table.concat(parts, " "))
        return { unbind = function() print("unbind") end }
      end
    end })
    hl.dsp = { exec_cmd = function(command) return command end }
    dofile(os.getenv("NOVA_PATH") .. "/default/hypr/bootstrap.lua")
  ' -e "$1" </dev/null
}

@test "toggles run in name order, and a workspace layout kept from before runs no more" {
  write_file "$TOGGLES/window-no-gaps.lua" 'hl.config({ general = { gaps_in = 0 } })'
  write_file "$TOGGLES/display-settings.lua" 'hl.monitor({ output = "eDP-1" })'
  write_file "$TOGGLES/notes.txt" 'hl.config({ never = true })'
  write_file "$LAYOUTS/2.lua" 'hl.workspace_rule({ workspace = "2", layout = "scrolling" })'
  run hypr 'require("default.hypr.toggles")'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "monitor {output=eDP-1}" ]
  [ "${lines[1]}" = "config {general={gaps_in=0}}" ]
  [ "${#lines[@]}" -eq 2 ]
}

# Windows tile one way, dwindle, or float: the scrolling layout (windows in a
# row that runs off the screen sideways) and its switch (SUPER + L) are gone,
# and nothing sets another layout.
@test "one tiling layout: nothing in the config sets or switches to another" {
  run grep -rnE 'scrolling *=|master *=|layout *= *"(scrolling|master|monocle|dwindle)"|layout: *(scrolling|master)|tiledLayout|workspace-layout' "$REPO_ROOT/data/hypr"
  [ "$status" -eq 1 ]
  [ ! -e "$REPO_ROOT/src/cli/bin/nova-hyprland-workspace-layout-toggle" ]
}

@test "a disabled device's name is only ever data" {
  write_file "$TOGGLES/touchpad-disabled-name" '") os.execute("touch '"$SCRATCH"'/ran") --'
  run hypr 'require("default.hypr.toggles")'
  [ "$status" -eq 0 ]
  [ "$output" = 'device {enabled=false,name=") os.execute("touch '"$SCRATCH"'/ran") --}' ]
  [ ! -e "$SCRATCH/ran" ]
}

@test "toggles come from XDG_STATE_HOME when it is set, where Nova's tools write them" {
  write_file "$SCRATCH/elsewhere/nova/toggles/hypr/window-no-gaps.lua" 'hl.config({ general = { gaps_in = 0 } })'
  write_file "$TOGGLES/window-no-gaps.lua" 'hl.config({ general = { gaps_in = 8 } })'
  XDG_STATE_HOME=$SCRATCH/elsewhere run hypr 'require("default.hypr.toggles")'
  [ "$status" -eq 0 ]
  [ "$output" = "config {general={gaps_in=0}}" ]
}

@test "no toggles, no layouts: nothing, and no error" {
  run hypr 'require("default.hypr.toggles")'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# The windows' look as the config leaves it: Nova's look.lua, then the
# theme's hyprland.lua, then the toggles, in the order hyprland.lua runs them
# (nova.lua, whose last step is the theme's file, then toggles.lua). Each
# hl.config is laid over the ones before, as Hyprland sets only the options
# it names; a colour or a gradient is one value. Prints every option set, a
# line each ("general.border_size=2"), sorted.
look() {
  HOME=$SCRATCH/home NOVA_PATH=$SCRATCH/nova lua -e '
    local set, lines = {}, {}
    local function over(into, from)
      for k, v in pairs(from) do
        if type(v) == "table" and v.colors == nil then
          if type(into[k]) ~= "table" then into[k] = {} end
          over(into[k], v)
        else
          into[k] = v
        end
      end
    end
    local function show(v)
      if type(v) ~= "table" then return tostring(v) end
      return table.concat(v.colors, " ") .. (v.angle and " " .. v.angle .. "deg" or "")
    end
    local function flat(t, at)
      for k, v in pairs(t) do
        if type(v) == "table" and v.colors == nil then flat(v, at .. k .. ".")
        else lines[#lines + 1] = at .. k .. "=" .. show(v) end
      end
    end
    hl = setmetatable({ config = function(t) over(set, t) end }, { __index = function() return function() end end })
    dofile(os.getenv("NOVA_PATH") .. "/default/hypr/bootstrap.lua")
    require("default.hypr.lib")
    require("default.hypr.look")
    nova.run_if_present(nova.state .. "/current/theme/hyprland.lua")
    require("default.hypr.toggles")
    flat(set, "")
    table.sort(lines)
    print(table.concat(lines, "\n"))' </dev/null
}

# theme/templates/hyprland.lua.tpl as `nova theme` renders it for a palette
# whose focused border is a gradient (the adaptive theme's), as the theme in
# use.
THEME_FILE=current/theme/hyprland.lua
theme() {
  local file=$SCRATCH/home/.local/state/nova/$THEME_FILE
  mkdir -p "${file%/*}"
  sed -E -e 's/\{\{ hypr_gradient hyprland_active_border [a-z_]+ \}\}/{ colors = { "#9fb8ff", "#d393db" }, angle = 45 }/' \
    -e 's/\{\{ hypr_gradient [a-z_]+ [a-z_]+ \}\}/"#747282"/' -e 's/\{\{ [^}]+ \}\}/121212/g' \
    "$REPO_ROOT/theme/templates/hyprland.lua.tpl" >"$file"
  fails grep -q '{{' "$file"
  luac -p "$file"
}

borders_off() {
  mkdir -p "$TOGGLES"
  cp "$REPO_ROOT/data/hypr/toggles/window-no-borders.lua" "$TOGGLES/"
}

@test "window borders off: its Lua compiles, and sets the border's width and nothing more" {
  luac -p "$REPO_ROOT/data/hypr/toggles/window-no-borders.lua"
  borders_off
  run hypr 'require("default.hypr.toggles")'
  [ "$status" -eq 0 ]
  [ "$output" = "config {general={border_size=0}}" ]
}

@test "window borders off: no border; the gaps, the corners, the shadow, the blur and the theme's colours as they were" {
  theme
  on=$(look)
  grep -qx 'general.border_size=2' <<<"$on"
  grep -qx 'general.gaps_out=10' <<<"$on"
  grep -qx 'decoration.rounding=8' <<<"$on"
  grep -qx 'general.col.active_border=#9fb8ff #d393db 45deg' <<<"$on"
  grep -qx 'general.col.inactive_border=#747282' <<<"$on"
  borders_off
  off=$(look)
  [ "$off" != "$on" ]
  [ "$off" = "${on/general.border_size=2/general.border_size=0}" ]
}

# No gaps takes the borders away with the gaps and the corners
# (toggles/window-no-gaps.lua): a border shows only while both allow it.
@test "window borders off and no gaps: each alone, both, and neither" {
  theme
  mkdir -p "$TOGGLES"
  shown() { grep -E '^general\.(border_size|gaps_in|gaps_out)=|^decoration\.rounding=' <<<"$(look)" | paste -sd' '; }
  [ "$(shown)" = "decoration.rounding=8 general.border_size=2 general.gaps_out=10" ]
  borders_off
  [ "$(shown)" = "decoration.rounding=8 general.border_size=0 general.gaps_out=10" ]
  cp "$REPO_ROOT/data/hypr/toggles/window-no-gaps.lua" "$TOGGLES/"
  [ "$(shown)" = "decoration.rounding=0 general.border_size=0 general.gaps_in=0 general.gaps_out=0" ]
  rm "$TOGGLES/window-no-borders.lua"
  [ "$(shown)" = "decoration.rounding=0 general.border_size=0 general.gaps_in=0 general.gaps_out=0" ]
}

# A theme may bring a hyprland.lua of its own (docs/themes.md), and a new
# theme is a new file: the toggles run after it, so borders stay off.
@test "window borders off holds over a theme's own hyprland.lua that sets a width, and keeps its colours" {
  write_file "$SCRATCH/home/.local/state/nova/$THEME_FILE" 'hl.config({ general = { border_size = 4, col = { active_border = "#ff0000" } } })'
  grep -qx 'general.border_size=4' <<<"$(look)"
  borders_off
  [ "$(look | grep -E '^general\.(border_size|col\.active_border)=' | paste -sd' ')" = "general.border_size=0 general.col.active_border=#ff0000" ]
}

# A window rule's border_size is that window's own, which general's does not
# reach: a rule giving one a border would keep it with borders off.
@test "no window rule gives a window a border of its own, which window borders off would leave" {
  run hypr 'require("default.hypr.lib") require("default.hypr.rules")'
  [ "$status" -eq 0 ]
  [ "$(grep -o 'border_size=[^,}]*' <<<"$output" | sort -u)" = "border_size=0" ]
}

@test "your modules and Nova's are found, ahead of Lua's own" {
  write_file "$SCRATCH/home/.config/hypr/mine.lua" 'mine = true'
  run hypr '
    require("hypr.mine")
    print(mine, package.searchpath("default.hypr.lib", package.path))'
  [ "$status" -eq 0 ]
  [ "$output" = "true	$SCRATCH/nova/default/hypr/lib.lua" ]
}

@test "nova.bind copies its options, so binds can share one table" {
  run hypr '
    require("default.hypr.lib")
    local shared = { locked = true }
    nova.bind("A", "First", "a", shared)
    nova.bind("B", "Second", "b", shared)
    print(shared.description)'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "bind A a {description=First,locked=true}" ]
  [ "${lines[1]}" = "bind B b {description=Second,locked=true}" ]
  [ "${lines[2]}" = "nil" ]
}

@test "nova.bind's shorthands" {
  run hypr '
    require("default.hypr.lib")
    nova.bind("A", nil, { nova = "browser" })
    nova.bind("B", nil, { launch = "app" })
    nova.bind("C", nil, { launch = "it'"'"'s", focus = "^it$" })
    nova.bind("D", nil, { tui = "btop" })
    nova.bind("E", nil, { tui = "btop", focus = true })'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "bind A nova-launch-browser {}" ]
  [ "${lines[1]}" = "bind B nova-launch -- app {}" ]
  [ "${lines[2]}" = "bind C nova-launch-or-focus '^it\$' 'nova-launch -- it'\\''s' {}" ]
  [ "${lines[3]}" = "bind D nova-launch-tui 'btop' {}" ]
  [ "${lines[4]}" = "bind E nova-launch-or-focus-tui 'btop' {}" ]
}

@test "SUPER + C, V and X: the shortcut pressed, let go 50 ms later; Insert's in a terminal" {
  run hypr '
    hl.dsp.send_key_state = function(k) return "key " .. k.mods .. "+" .. k.key .. " " .. k.state end
    hl.dispatch = function(what) print(what) end
    hl.timer = function(f, when) print("after " .. when.timeout .. " " .. when.type) f() end
    local keys, active = {}, nil
    hl.bind = function(combo, action) keys[combo] = action end
    hl.get_active_window = function() return active end
    require("default.hypr.lib")
    require("default.hypr.keys.clipboard")
    for _, window in ipairs({ false, { tags = { "browser" } }, { tags = { "terminal*" } }, { tags = { "terminal" } } }) do
      active = window or nil
      for _, combo in ipairs({ "SUPER + C", "SUPER + V", "SUPER + X" }) do keys[combo]() end
    end
    print(keys["SUPER + CTRL + V"])'
  [ "$status" -eq 0 ]
  plain=$'key CTRL+C down\nafter 50 oneshot\nkey CTRL+C up\nkey CTRL+V down\nafter 50 oneshot\nkey CTRL+V up\nkey CTRL+X down\nafter 50 oneshot\nkey CTRL+X up'
  terminal=$'key CTRL+Insert down\nafter 50 oneshot\nkey CTRL+Insert up\nkey SHIFT+Insert down\nafter 50 oneshot\nkey SHIFT+Insert up\nkey CTRL+X down\nafter 50 oneshot\nkey CTRL+X up'
  [ "$output" = "$plain"$'\n'"$plain"$'\n'"$terminal"$'\n'"$terminal"$'\nnova-shell shell toggle nova.clipboard' ]
}

# PRINT goes to the shell's screen picker, which freezes the screen as the key
# goes down; without the shell's backgrounds on screen (it is restarting, or
# stopped), to the command, which picks with slurp.
@test "PRINT is the shell's while it is there, and the command's without it" {
  run hypr '
    local keys, layers = {}, {}
    hl.bind = function(combo, action) keys[combo] = action end
    hl.dsp.global = function(name) return "global " .. name end
    hl.get_layers = function(filter)
      local found = {}
      for _, layer in ipairs(layers) do
        if layer.namespace == filter.namespace then found[#found + 1] = layer end
      end
      return found
    end
    require("default.hypr.lib")
    require("default.hypr.keys.capture")
    keys["PRINT"]()
    layers = { { namespace = "nova-background", mapped = false } }
    keys["PRINT"]()
    layers = { { namespace = "nova-bar", mapped = true }, { namespace = "nova-background", mapped = true } }
    keys["PRINT"]()'
  [ "$status" -eq 0 ]
  [ "$(grep -e '^dispatch' <<<"$output")" = $'dispatch nova-capture-screenshot\ndispatch nova-capture-screenshot\ndispatch global nova:screenshot' ]
}

@test "o is nova, for configs written before it was named" {
  run hypr 'require("default.hypr.lib") print(o == nova)'
  [ "$output" = "true" ]
}

# input.lua: four fingers sideways switch workspaces with Hyprland's own
# swipe, which follows the fingers (a Lua function would run only once they
# lift), and it stops at the last workspace rather than making one. Three
# fingers are the apps', and the direction is Hyprland's, the Mac's.
@test "four fingers sideways swipe between workspaces, and no new one is made past the last" {
  run hypr 'require("default.hypr.lib") require("default.hypr.input")'
  [ "$status" -eq 0 ]
  [ "$(grep '^gesture ' <<<"$output")" = "gesture {action=workspace,direction=horizontal,fingers=4}" ]
  [[ $output == *"gestures={workspace_swipe_create_new=false}"* ]]
  [[ $output != *workspace_swipe_invert* ]]
}

# input.lua: the keys are the layout's own, Caps Lock among them, with no
# Compose key or both-Shifts Caps Lock in its place.
@test "Caps Lock is Caps Lock: Nova's input settings remap no key" {
  run hypr 'require("default.hypr.lib") require("default.hypr.input")'
  [ "$status" -eq 0 ]
  options=$(grep -o 'kb_options=[^,}]*' <<<"$output")
  [ -n "$options" ]
  [[ $options != *caps* && $options != *compose* && $options != *shift:* ]]
}

# rules.lua: the shell's windows float in the middle, by their class alone:
# Quick Look and the Calculator size themselves (to what Quick Look shows, to
# the Calculator's keys), and the file picker is titled as the app asks, so
# the rule names no title and gives no size, the floating-window tag's
# 875x600 included.
@test "the shell's windows float in the middle of the screen at the size they ask for" {
  run hypr 'require("default.hypr.lib") require("default.hypr.rules")'
  [ "$status" -eq 0 ]
  rule=$(grep -F 'org\.quickshell' <<<"$output")
  [ "$(wc -l <<<"$rule")" -eq 1 ]
  [[ $rule == *'center=true,float=true,match={class=^org\.quickshell$}'* ]]
  [[ $rule != *title=* && $rule != *size=* && $rule != *floating-window* ]]
}

# Chrome's first windows, its terms of service and its welcome, come before
# Chrome has named itself: a window with no app ID. Hyprland tiles any window
# that does not ask to float, and these do not, so a rule floats them; and no
# rule tiles a browser's dialogs, which do ask to (a parent, a fixed size).
@test "a window that names no app floats in the middle, and nothing tiles a browser's dialogs" {
  run hypr 'require("default.hypr.lib") require("default.hypr.rules")'
  [ "$status" -eq 0 ]
  grep -qxF 'window_rule {center=true,float=true,match={class=^$,xwayland=false}}' <<<"$output"
  # No rule for the browsers' windows tiles them, however it names them: by
  # their tag, or by a class written as rules.lua writes them ([gG]oogle-
  # [cC]hrome reads google-chrome).
  local rules browsers='chrom|brave|vivaldi|edge|firefox|zen|librewolf|helium'
  rules=$(sed -E 's/\[([a-zA-Z])([a-zA-Z])\]/\1/g' <<<"$output")
  grep -qiE "$browsers" <<<"$rules"
  run grep -iE "$browsers" <<<"$(grep 'tile=true' <<<"$rules")"
  [ "$status" -eq 1 ]
}

# Escape for dictation and the region picker's keys live while their layer is
# up: slurp opens one per display, and the keys go when the last one closes.
# The closing layer is still listed, unmapped, as its event fires.
@test "keys bound while a layer is up go with the last of its layers" {
  run hypr '
    require("default.hypr.lib")
    local handlers, layers = { ["layer.opened"] = {}, ["layer.closed"] = {} }, {}
    hl.on = function(event, fn) table.insert(handlers[event], fn) end
    hl.get_layers = function(filter)
      local found = {}
      for _, layer in pairs(layers) do
        if layer.namespace == filter.namespace then found[#found + 1] = layer end
      end
      return found
    end
    local function open(address, namespace)
      layers[address] = { address = address, namespace = namespace, mapped = true }
      for _, fn in ipairs(handlers["layer.opened"]) do fn(layers[address]) end
    end
    local function close(address)
      layers[address].mapped = false
      for _, fn in ipairs(handlers["layer.closed"]) do fn(layers[address]) end
      layers[address] = nil
    end
    nova.bind_while_layer("selection", function() return { nova.bind("RETURN", "Pick", "pick") } end)
    open("0x1", "selection")
    open("0x2", "selection")
    open("0x3", "other")
    print("closing")
    close("0x1")
    close("0x3")
    print("closing the last")
    close("0x2")
    print("one closes unseen")
    open("0x4", "selection")
    layers["0x4"] = nil
    open("0x5", "selection")
    close("0x5")'
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'bind RETURN pick {description=Pick}\nclosing\nclosing the last\nunbind\none closes unseen\nbind RETURN pick {description=Pick}\nunbind')" ]
}

# The session's start (autostart.lua), with the displays Hyprland came up with,
# each name:scale or name:scale:off: prints what it sets and runs, in order.
# With SHRINKS set, Hyprland is Nova's, which has xwayland.scale.
session_start() { # display...
  DISPLAYS="$*" HOME=$SCRATCH/home NOVA_PATH=$SCRATCH/nova lua -e '
    local displays = {}
    for word in os.getenv("DISPLAYS"):gmatch("%S+") do
      local name, scale, off = word:match("^([^:]+):([^:]+):?(.*)$")
      displays[#displays + 1] = { name = name, scale = tonumber(scale), enabled = off ~= "off" }
    end
    local start
    hl = {
      on = function(event, callback) if event == "hyprland.start" then start = callback end end,
      get_monitors = function()
        if os.getenv("BROKEN") then error("no monitors today") end
        return displays
      end,
      get_config = function(key)
        if key == "xwayland.scale" and os.getenv("SHRINKS") then return 0 end
      end,
      config = function(values) print("config xwayland.scale=" .. tostring(values.xwayland.scale)) end,
      env = function(name, value) print("env " .. name .. "=" .. value) end,
      exec_cmd = function(command) print("exec " .. command) end,
    }
    dofile(os.getenv("NOVA_PATH") .. "/default/hypr/bootstrap.lua")
    require("default.hypr.lib")
    require("default.hypr.autostart")
    start()' </dev/null
}

# Java reads its scale from J2D_UISCALE alone; the other X11 toolkits read the
# X server's, which nova-hyprland-x11-scale tells. GDK_SCALE is not set: GTK
# would take it over the X server's, and draw its text twice as large.
@test "start: Java gets the built-in panel's scale before anything is started with the environment, and GTK no GDK_SCALE" {
  unset GDK_SCALE J2D_UISCALE NOVA_X11_SCALE
  run session_start eDP-1:2 DP-1:1
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "env J2D_UISCALE=2" ]
  [[ ${lines[1]} == "exec systemctl --user import-environment "* ]]
  [ "${lines[3]}" = "exec timeout -k 2 15 nova-theme refresh; exec nova-launch-shell" ]
  [[ $output != *GDK_SCALE* ]]
}

# A card Hyprland was started with for a display plugged into it, and its EGL
# driver, are Hyprland's alone (nova-hw-desktop-gpus): before anything starts
# or the environment is handed on to systemd, the session's values are back.
@test "start: the session's cards and EGL drivers are back before anything starts, and nothing is set without them" {
  unset GDK_SCALE J2D_UISCALE NOVA_X11_SCALE
  local mesa=/usr/share/glvnd/egl_vendor.d/50_mesa.json
  NOVA_APPS_AQ_DRM_DEVICES=/dev/dri/igpu NOVA_APPS_EGL_VENDOR_LIBRARY_FILENAMES=$mesa run session_start eDP-1:2
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "env AQ_DRM_DEVICES=/dev/dri/igpu" ]
  [ "${lines[1]}" = "env __EGL_VENDOR_LIBRARY_FILENAMES=$mesa" ]
  [ "${lines[2]}" = "env J2D_UISCALE=2" ]
  [[ ${lines[3]} == "exec systemctl --user import-environment "* ]]
  NOVA_APPS_AQ_DRM_DEVICES=/dev/dri/igpu run session_start eDP-1:2
  [ "${lines[0]}" = "env AQ_DRM_DEVICES=/dev/dri/igpu" ]
  [[ $output != *__EGL_VENDOR_LIBRARY_FILENAMES* ]]
  unset NOVA_APPS_AQ_DRM_DEVICES NOVA_APPS_EGL_VENDOR_LIBRARY_FILENAMES
  run session_start eDP-1:2
  [[ $output != *AQ_DRM_DEVICES* && $output != *__EGL_VENDOR_LIBRARY_FILENAMES* ]]
}

@test "start: the scale is rounded, set only from 2, and the largest display's without a panel on" {
  unset GDK_SCALE J2D_UISCALE NOVA_X11_SCALE
  run session_start eDP-1:1.6
  [ "${lines[0]}" = "env J2D_UISCALE=2" ]
  run session_start eDP-1:1.5 DP-1:3
  [ "${lines[0]}" = "env J2D_UISCALE=2" ]
  run session_start eDP-1:1.25 DP-1:2
  [[ $output != *J2D_UISCALE* ]]
  run session_start DP-1:1 HDMI-A-1:1.5
  [ "${lines[0]}" = "env J2D_UISCALE=2" ]
  run session_start eDP-1:2:off DP-1:1
  [[ $output != *J2D_UISCALE* ]]
  run session_start DP-1:1
  [[ $output != *J2D_UISCALE* ]]
  run session_start
  [[ $output != *J2D_UISCALE* ]]
}

@test "start: NOVA_X11_SCALE is the scale, a J2D_UISCALE or GDK_SCALE of yours is kept, and a failure finding the scale costs nothing else" {
  unset GDK_SCALE J2D_UISCALE
  NOVA_X11_SCALE=3 run session_start eDP-1:2
  [ "${lines[0]}" = "env J2D_UISCALE=3" ]
  NOVA_X11_SCALE=1 run session_start eDP-1:2
  [[ $output != *J2D_UISCALE* ]]
  # Not a whole number from 1 to 9: the displays' then.
  NOVA_X11_SCALE=1.5 run session_start eDP-1:2
  [ "${lines[0]}" = "env J2D_UISCALE=2" ]
  unset NOVA_X11_SCALE
  J2D_UISCALE=1 run session_start eDP-1:2
  [[ $output != *"env J2D_UISCALE"* ]]
  GDK_SCALE=1 run session_start eDP-1:2
  [[ $output != *"env J2D_UISCALE"* ]]
  [[ $output != *"env GDK_SCALE"* ]]
  [[ $output == *"; exec nova-launch-shell"* ]]
  BROKEN=1 run session_start eDP-1:2
  [ "$status" -eq 0 ]
  [[ $output != *"env J2D_UISCALE"* ]]
  [[ $output == *"; exec nova-launch-shell"* ]]
}

# Nova's Hyprland shrinks X11 windows on displays of a lower scale, so they
# draw at the largest display's, rounded up, and Hyprland is told it first.
@test "start: with Nova's Hyprland the scale is the largest display's rounded up, and xwayland.scale is set to it" {
  unset GDK_SCALE J2D_UISCALE NOVA_X11_SCALE
  export SHRINKS=1
  run session_start eDP-1:2 DP-1:1.5
  [ "${lines[0]}" = "config xwayland.scale=2" ]
  [ "${lines[1]}" = "env J2D_UISCALE=2" ]
  run session_start eDP-1:1 DP-1:1.5
  [ "${lines[0]}" = "config xwayland.scale=2" ]
  run session_start eDP-1:1.25
  [ "${lines[0]}" = "config xwayland.scale=2" ]
  run session_start eDP-1:2:off DP-1:3
  [ "${lines[0]}" = "config xwayland.scale=3" ]
  run session_start eDP-1:1 DP-1:1.0000001
  [ "${lines[0]}" = "config xwayland.scale=1" ]
  [[ $output != *J2D_UISCALE* ]]
  run session_start
  [ "${lines[0]}" = "config xwayland.scale=1" ]
  NOVA_X11_SCALE=3 run session_start eDP-1:2
  [ "${lines[0]}" = "config xwayland.scale=3" ]
  # A J2D_UISCALE of yours is Java's alone; a GDK_SCALE of yours leaves X11 to you.
  J2D_UISCALE=1 run session_start eDP-1:2 DP-1:1.5
  [ "${lines[0]}" = "config xwayland.scale=2" ]
  [[ $output != *"env J2D_UISCALE"* ]]
  GDK_SCALE=2 run session_start eDP-1:2 DP-1:1.5
  [[ $output != *xwayland* ]]
  [[ $output != *"env J2D_UISCALE"* ]]
}

# What the session's environment holds reaches the shell and the greeter,
# which have to show at login whatever the desktop portal does. With
# GTK_USE_PORTAL, GTK 3 (Qt's GTK theme starts it in both) waits on the portal
# with no time limit; nova-launch gives it to apps alone. Only comments may
# name it in data/, and Nova's uwsm env file's unset.
@test "GTK_USE_PORTAL is set nowhere in data/: apps alone get it, from nova-launch" {
  # All of data/: the session's environment also comes from uwsm's env.d,
  # some of it a model's (a profile's uwsm-env). Unset is what it may be.
  run grep -rnE 'GTK_USE_PORTAL' "$REPO_ROOT/data"
  [ -z "$(grep -vE '^[^:]+:[0-9]+:[[:space:]]*(--|#|unset GTK_USE_PORTAL$)' <<<"$output")" ]
  # Nova's uwsm env file unsets it after the profile's variables, so none
  # brings it into the session.
  env_file=$REPO_ROOT/data/session/uwsm/10-nova
  profile_line=$(grep -n 'nova-session-profile)' "$env_file" | cut -d: -f1)
  unset_line=$(grep -nx 'unset GTK_USE_PORTAL' "$env_file" | cut -d: -f1)
  [ -n "$profile_line" ] && [ -n "$unset_line" ] && ((unset_line > profile_line))
}

# env.lua: the scale nova-hyprland-x11-scale last chose survives a reload, on
# a Hyprland that has the option.
@test "a reload keeps xwayland.scale from the runtime directory, only on Nova's Hyprland" {
  run_env() {
    XDG_RUNTIME_DIR=$SCRATCH/run HOME=$SCRATCH/home NOVA_PATH=$SCRATCH/nova lua -e '
      hl = setmetatable({
        get_config = function(key) if key == "xwayland.scale" and os.getenv("SHRINKS") then return 0 end end,
        config = function(values)
          if values.xwayland and values.xwayland.scale then print("xwayland.scale=" .. values.xwayland.scale) end
        end,
      }, { __index = function() return function() end end })
      dofile(os.getenv("NOVA_PATH") .. "/default/hypr/bootstrap.lua")
      require("default.hypr.lib")
      require("default.hypr.env")' </dev/null
  }
  mkdir -p "$SCRATCH/run/nova"
  run run_env
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  echo 2 >"$SCRATCH/run/nova/x11-scale"
  SHRINKS=1 run run_env
  [ "$status" -eq 0 ]
  [ "$output" = "xwayland.scale=2" ]
  run run_env
  [ -z "$output" ]
  echo 'nonsense' >"$SCRATCH/run/nova/x11-scale"
  SHRINKS=1 run run_env
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# rules.lua: a game, by what it says it is or by its name, loses the
# see-through every window starts with, before the rule that gives it, and
# keeps the screen on while fullscreen.
@test "games are opaque, and keep the screen on while fullscreen" {
  run hypr 'require("default.hypr.lib") require("default.hypr.rules")'
  [ "$status" -eq 0 ]
  local game='idle_inhibit=fullscreen,match={%s},opacity=1 1,tag=-default-opacity}'
  # shellcheck disable=SC2059 # the rule's shape, filled in
  grep -qxF "window_rule {$(printf "$game" 'content=game')" <<<"$output"
  local by_name
  by_name=$(grep -F 'steam_app_' <<<"$output")
  [[ $by_name == *'.+\.exe'* && $by_name == *'Minecraft.*'* && $by_name == *gamescope* && $by_name == *retroarch* ]]
  [[ $by_name == *'opacity=1 1,tag=-default-opacity}' ]]
  # Both after every window gets the tag, and before what still has it is made see-through.
  local tagged games seen
  tagged=$(grep -n 'tag=+default-opacity' <<<"$output" | head -1 | cut -d: -f1)
  games=$(grep -n 'content=game' <<<"$output" | cut -d: -f1)
  seen=$(grep -n 'opacity=0.985 0.96' <<<"$output" | cut -d: -f1)
  ((tagged < games && games < seen))
}

# look.lua: Hyprland leaves out an animation that names a curve it has not
# made, or one of the other kind (a spring given as bezier =), and shows the
# error across the top of the screen. Windows move on a spring damped enough
# not to pass their place: a window's edge that overshoots its tile and comes
# back reads as a wobble.
@test "every animation's curve is one Hyprland has, of its kind, and the windows' spring does not overshoot" {
  run hypr '
    -- Made by Hyprland itself: a bezier "default" and "linear", a spring "default".
    local made = { bezier = { default = true, linear = true }, spring = { default = true } }
    local springs = {}
    hl.curve = function(name, curve)
      if curve.type == "spring" then
        -- Hyprland makes no spring with a value of 0.5 or less; damping was
        -- spelt dampening once, and still is taken.
        curve.damping = curve.damping or curve.dampening
        for _, key in ipairs({ "stiffness", "damping", "mass" }) do
          assert(type(curve[key]) == "number" and curve[key] > 0.5, name .. ": " .. key .. " must be over 0.5")
        end
        springs[name] = curve
      end
      made[curve.type][name] = true
    end
    hl.animation = function(a)
      if a.enabled == false then print(a.leaf .. " off") return end
      assert(a.speed and a.speed > 0 and a.speed <= 100, a.leaf .. ": hl.animation asks for a speed over 0, at most 100")
      if a.bezier then
        assert(made.bezier[a.bezier], a.leaf .. ": no bezier " .. a.bezier)
        print(a.leaf .. " " .. a.bezier .. " bezier")
      else
        assert(made.spring[a.spring or ""], a.leaf .. ": no spring " .. tostring(a.spring))
        local s = springs[a.spring]
        local ratio = s and s.damping / (2 * math.sqrt(s.stiffness * s.mass)) or 0
        print(a.leaf .. " " .. a.spring .. " " .. (ratio >= 0.9 and "damped" or "overshoots"))
      end
    end
    hl.config = function() end
    require("default.hypr.look")'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  local leaf
  for leaf in windows windowsIn; do
    # The last word on a leaf is Hyprland's: a spring damped to 0.9 of
    # critical or more, which passes its place by about 0.15% of the way at
    # most (Hyprland's own spring, "default", by 1.7%).
    grep -E "^$leaf " <<<"$output" | tail -1 | grep -q ' damped$' || { echo "$leaf: $(grep -E "^$leaf " <<<"$output" | tail -1)"; false; }
  done
}

# A display plugged in while the screen is locked shows the lock, never the
# desktop: Hyprland draws no window under its session lock on any screen, a
# new one too, unless misc:session_lock_xray is on, and a layer rule's
# above_lock puts a layer over the lock. Nothing of Nova's, in its configs or
# in what its tools tell Hyprland, sets either (the lock's own surface on the
# new screen: tests/qml/lock-screens-test.qml).
@test "nothing of Nova's draws the desktop under the lock, on a display plugged in under it too" {
  run bash -c "grep -rnE --exclude='*.md' 'session_lock_xray|above_?lock' '$REPO_ROOT/data' '$REPO_ROOT/src' | grep -vE '^[^:]+:[0-9]+:[[:space:]]*(--|#|//)'"
  [ "$status" -eq 1 ] || { echo "$output"; false; }
  # The rule for the lock dying stays as it is: a shell started again takes
  # the lock back, and until then Hyprland shows its own lock-missing screen.
  run hypr '
    hl.config = function(t) if t.misc then for k, v in pairs(t.misc) do print(k .. "=" .. tostring(v)) end end end
    require("default.hypr.behavior")'
  [ "$status" -eq 0 ]
  grep -qx 'allow_session_lock_restore=true' <<<"$output"
  fails grep -q 'session_lock_xray' <<<"$output"
}

# Variable refresh for a fullscreen game or video only (misc:vrr 3, as
# Hyprland calls it fullscreen_game): not always (1), nor for any fullscreen
# window (2), where some displays flicker as the rate changes.
@test "variable refresh is on for a fullscreen game or video, and only there" {
  run hypr '
    hl.config = function(t) if t.misc then for k, v in pairs(t.misc) do print(k .. "=" .. tostring(v)) end end end
    require("default.hypr.behavior")'
  [ "$status" -eq 0 ]
  [ "$(grep '^vrr=' <<<"$output")" = "vrr=3" ]
  # Nothing else of Nova's sets it, for a display or the whole. displays.lua
  # names it only among the keys a remembered rule may hold, with the values
  # Hyprland takes (one of yours, from your catch-all).
  run bash -c "grep -rnE --exclude='*.md' '\\bvrr\\b' '$REPO_ROOT/data' '$REPO_ROOT/src' | grep -vE '^[^:]+:[0-9]+:[[:space:]]*(--|#|//)' | grep -v 'data/hypr/behavior.lua' | grep -vxE '[^:]*/data/hypr/displays.lua:[0-9]+:  vrr = number_in\\(-1, 3, true\\),'"
  [ "$status" -eq 1 ] || { echo "$output"; false; }
}
