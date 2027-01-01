#!/usr/bin/env bats

# Nova's Hyprland config (data/hypr): read whole by Hyprland itself
# (--verify-config), and its parts against a stand-in for Hyprland's Lua that
# prints what they ask for.

load ../test_helper

setup() {
  setup_scratch
  export HOME=$SCRATCH/home NOVA_PATH=$SCRATCH/nova
  mkdir -p "$NOVA_PATH/default" "$HOME/.config/nova/hypr"
  ln -s "$REPO_ROOT/data/hypr" "$NOVA_PATH/default/hypr"
  MINE=$HOME/.config/nova/hypr
  TOGGLES=$HOME/.local/state/nova/toggles/hypr
  THEME=$HOME/.local/state/nova/current/theme/hyprland.lua
}

teardown() { teardown_scratch; }

# The config as the session starts Hyprland with it: "config ok", or what is
# wrong and where, and Hyprland fails.
verify() { Hyprland --verify-config --config "$NOVA_PATH/default/hypr/hyprland.lua"; }

# theme/templates/hyprland.lua.tpl as `nova theme` renders it for a palette
# whose focused border is a gradient (the adaptive theme's), as the theme in
# use.
theme() {
  mkdir -p "${THEME%/*}"
  sed -E -e 's/\{\{ hypr_gradient hyprland_active_border [a-z_]+ \}\}/{ colors = { "#9fb8ff", "#d393db" }, angle = 45 }/' \
    -e 's/\{\{ hypr_gradient [a-z_]+ [a-z_]+ \}\}/"#747282"/' -e 's/\{\{ [^}]+ \}\}/121212/g' \
    "$REPO_ROOT/theme/templates/hyprland.lua.tpl" >"$THEME"
  fails grep -q '{{' "$THEME"
}

toggle() { # name...
  local name
  mkdir -p "$TOGGLES"
  for name; do cp "$REPO_ROOT/data/hypr/toggles/$name.lua" "$TOGGLES/"; done
}

# Runs a Lua chunk after a stand-in hl that prints each call, and a require
# that takes a pattern, as Hyprland's does.
hypr() { # lua
  lua -e '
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
    local plain = require
    require = function(name)
      if not name:find("*", 1, true) then return plain(name) end
      local any
      for file in io.popen("ls " .. name .. " 2>/dev/null"):lines() do
        any = true
        dofile(file)
      end
      if not any then error("module " .. name .. " not found") end
    end
    dofile(os.getenv("NOVA_PATH") .. "/default/hypr/bootstrap.lua")
    require("default.hypr.lib")
  ' -e "$1" </dev/null
}

# ------------------------------------------------------ read by Hyprland itself

@test "Hyprland takes the whole config: as it comes, with a theme, every switch on and a new home's own files" {
  run verify
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ $output == *"config ok"* ]]
  theme
  cp "$REPO_ROOT"/data/skel/.config/nova/hypr/*.lua "$MINE/"
  for file in "$REPO_ROOT"/data/hypr/toggles/*.lua; do toggle "$(basename "$file" .lua)"; done
  run verify
  [ "$status" -eq 0 ] || { echo "$output"; false; }
}

@test "a mistake in a file of yours is shown with its file and line, and costs nothing else" {
  write_file "$MINE/monitors.lua" $'-- mine\nhl.monitor({ output = "DP-1", mode = \n'
  write_file "$MINE/bindings.lua" $'nova.bind("SUPER + F1", "Mine", "mine")\nnova.no_such_thing()\n'
  write_file "$MINE/input.lua" $'hl.config({ input = { no_such_option = true } })\n'
  write_file "$MINE/looknfeel.lua" "io.open('$SCRATCH/looknfeel', 'w'):close()"
  write_file "$TOGGLES/last.lua" "
    local out = io.open('$SCRATCH/last', 'w')
    out:write(#nova.shortcuts, ' ', nova.displays and 'displays' or '', '\\n')
    out:close()"
  run verify
  [ "$status" -ne 0 ]
  [[ $output == *hypr.monitors*monitors.lua:3:* ]] || { echo "$output"; false; }
  [[ $output == *hypr.bindings*bindings.lua:2:* ]] || { echo "$output"; false; }
  [[ $output == *no_such_option* ]] || { echo "$output"; false; }
  # The files after them, and Nova's own, all the same.
  [ -e "$SCRATCH/looknfeel" ]
  read -r shortcuts displays <"$SCRATCH/last"
  ((shortcuts > 150))
  [ "$displays" = displays ]
}

@test "what a newer Hyprland no longer has costs the file it is in, and not the desktop" {
  local file what shortcuts
  rm "$NOVA_PATH/default/hypr"
  cp -r "$REPO_ROOT/data/hypr" "$SCRATCH/hypr"
  # What the config asks for, as its last file finds it.
  write_file "$TOGGLES/last.lua" "
    local out = io.open('$SCRATCH/last', 'w')
    out:write(#nova.shortcuts, ' ', STARTS or 0, '\\n')
    out:close()"
  write_file "$MINE/looknfeel.lua" "io.open('$SCRATCH/looknfeel', 'w'):close()"
  for file in autostart behavior cursor displays env input keyboard login look rules keys/{apps,capture,clipboard,desktop,media,windows}; do
    for what in 'hl.no_longer_there({})' 'hl.config({ general = { no_longer_there = 1 } })'; do
      rm -rf "$NOVA_PATH/default/hypr" "$SCRATCH"/{last,looknfeel}
      cp -r "$SCRATCH/hypr" "$NOVA_PATH/default/hypr"
      sed -i '1i local on = hl.on; hl.on = function(name, run) if name == "hyprland.start" then STARTS = (STARTS or 0) + 1 end; return on(name, run) end' \
        "$NOVA_PATH/default/hypr/bootstrap.lua"
      sed -i "1i $what" "$NOVA_PATH/default/hypr/$file.lua"
      run verify
      [[ $status -ne 0 && $output == *"$file.lua"*no_longer_there* ]] || { echo "$file: $output"; false; }
      [ -e "$SCRATCH/looknfeel" ] || { echo "$file, $what: your files are not read"; false; }
      read -r shortcuts starts <"$SCRATCH/last" || { echo "$file, $what: the switches are not read"; false; }
      # The other files' keys, and what the session starts: one each in autostart, displays and login.
      ((shortcuts > 80)) || { echo "$file, $what: $shortcuts shortcuts"; false; }
      [[ $starts -eq 3 || $file == @(autostart|displays|login) ]] || { echo "$file, $what: the shell does not start"; false; }
    done
  done
}

@test "a broken theme, a broken switch and a broken list of shortcuts cost nothing else" {
  write_file "$THEME" 'this is not Lua'
  write_file "$MINE/shortcuts.lua" 'nor is this'
  write_file "$TOGGLES/a.lua" 'nor("this")'
  write_file "$TOGGLES/b.lua" "io.open('$SCRATCH/b', 'w'):close()"
  run verify
  [ "$status" -ne 0 ]
  [[ $output == *"$THEME"* && $output == *"$TOGGLES/a.lua"* ]] || { echo "$output"; false; }
  [ -e "$SCRATCH/b" ]
}

# --------------------------------------------------------------- the switches

@test "toggles run in name order, from XDG_STATE_HOME when it is set" {
  write_file "$TOGGLES/window-no-gaps.lua" 'hl.config({ general = { gaps_in = 0 } })'
  write_file "$TOGGLES/display-settings.lua" 'hl.monitor({ output = "eDP-1" })'
  write_file "$TOGGLES/notes.txt" 'hl.config({ never = true })'
  run hypr 'require("default.hypr.toggles")'
  [ "$output" = $'monitor {output=eDP-1}\nconfig {general={gaps_in=0}}' ]
  write_file "$SCRATCH/elsewhere/nova/toggles/hypr/window-no-gaps.lua" 'hl.config({ general = { gaps_in = 1 } })'
  XDG_STATE_HOME=$SCRATCH/elsewhere run hypr 'require("default.hypr.toggles")'
  [ "$output" = "config {general={gaps_in=1}}" ]
  XDG_STATE_HOME=$SCRATCH/none run hypr 'require("default.hypr.toggles")'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "a disabled device's name is only ever data" {
  write_file "$TOGGLES/touchpad-disabled-name" '") os.execute("touch '"$SCRATCH"'/ran") --'
  run hypr 'require("default.hypr.toggles")'
  [ "$status" -eq 0 ]
  [ "$output" = 'device {enabled=false,name=") os.execute("touch '"$SCRATCH"'/ran") --}' ]
  [ ! -e "$SCRATCH/ran" ]
}

# The windows' look as the config leaves it: Nova's, the theme's, then the
# toggles, each option a line ("general.border_size=2"), sorted.
look() {
  hypr '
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
    require("default.hypr.look")
    pcall(require, "current.theme.hyprland")
    require("default.hypr.toggles")
    flat(set, "")
    table.sort(lines)
    print(table.concat(lines, "\n"))'
}

@test "window borders off: no border, over a theme's own width too, and all the rest as it was" {
  theme
  on=$(look)
  grep -qx 'general.border_size=2' <<<"$on"
  grep -qx 'general.col.active_border=#9fb8ff #d393db 45deg' <<<"$on"
  grep -qx 'general.col.inactive_border=#747282' <<<"$on"
  toggle window-no-borders
  [ "$(look)" = "${on/general.border_size=2/general.border_size=0}" ]
  write_file "$THEME" 'hl.config({ general = { border_size = 4, col = { active_border = "#ff0000" } } })'
  [ "$(look | grep -E '^general\.(border_size|col\.active_border)=' | paste -sd' ')" = "general.border_size=0 general.col.active_border=#ff0000" ]
}

@test "gaps, borders and corners are on the 4 px grid, and no gaps takes all three away" {
  shown() { grep -E '^general\.(border_size|gaps_in|gaps_out)=|rounding=' <<<"$(look)" | paste -sd' '; }
  # A gap between two windows is twice gaps_in: as wide as the screen's edge. A
  # group's tabs have the corners of the windows under them.
  [ "$(shown)" = "decoration.rounding=8 general.border_size=2 general.gaps_in=4 general.gaps_out=8 group.groupbar.gradient_rounding=8" ]
  toggle window-no-gaps
  [ "$(shown)" = "decoration.rounding=0 general.border_size=0 general.gaps_in=0 general.gaps_out=0 group.groupbar.gradient_rounding=0" ]
}

@test "reduced motion: every animation is off, a theme's or yours too" {
  write_file "$THEME" 'hl.config({ animations = { enabled = true } })'
  toggle reduce-motion
  look | grep -qx 'animations.enabled=false'
}

# ------------------------------------------------------------------- the keys

@test "nova.bind copies its options, so binds can share one table" {
  run hypr '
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

@test "SUPER + C, V and X: the shortcut pressed, let go 50 ms later; with Shift in a terminal" {
  run hypr '
    hl.dsp.send_key_state = function(k) return "key " .. k.mods .. "+" .. k.key .. " " .. k.state end
    hl.dispatch = function(what) print(what) end
    hl.timer = function(f, when) print("after " .. when.timeout .. " " .. when.type) f() end
    local keys, active = {}, nil
    hl.bind = function(combo, action) keys[combo] = action end
    hl.get_active_window = function() return active end
    hl.get_layers = function() return {} end
    require("default.hypr.keys.clipboard")
    for _, window in ipairs({ false, { tags = { "browser" } }, { tags = { "terminal*" } }, { tags = { "terminal" } } }) do
      active = window or nil
      for _, combo in ipairs({ "SUPER + C", "SUPER + V", "SUPER + X" }) do keys[combo]() end
    end
    print(keys["SUPER + CTRL + V"])'
  [ "$status" -eq 0 ]
  plain=$'key CTRL+C down\nafter 50 oneshot\nkey CTRL+C up\nkey CTRL+V down\nafter 50 oneshot\nkey CTRL+V up\nkey CTRL+X down\nafter 50 oneshot\nkey CTRL+X up'
  terminal=$'key CTRL SHIFT+C down\nafter 50 oneshot\nkey CTRL SHIFT+C up\nkey CTRL SHIFT+V down\nafter 50 oneshot\nkey CTRL SHIFT+V up\nkey CTRL+X down\nafter 50 oneshot\nkey CTRL+X up'
  [ "$output" = "$plain"$'\n'"$plain"$'\n'"$terminal"$'\n'"$terminal"$'\nnova-shell shell toggle nova.clipboard' ]
}

@test "SUPER + V in the shell's menu or panel over a terminal is a field's Ctrl + V, which has no Shift" {
  run hypr '
    hl.dsp.send_key_state = function(k) return k.state == "down" and k.mods .. "+" .. k.key end
    hl.dispatch = function(what) if what then print(what) end end
    hl.timer = function(f) f() end
    local keys, layers = {}, {}
    hl.bind = function(combo, action) keys[combo] = action end
    hl.get_active_window = function() return { tags = { "terminal*" } } end
    hl.get_layers = function() return layers end
    require("default.hypr.keys.clipboard")
    local function over(namespace, takes, mapped)
      layers = { { namespace = "nova-bar", keyboard_interactivity = 0, mapped = true }, { namespace = namespace, keyboard_interactivity = takes, mapped = mapped } }
      keys["SUPER + V"]()
    end
    over("nova-menu", 1, true)
    over("nova-keyboard-panel", 2, true)
    over("nova-menu", 1, false)
    over("nova-keyboard-panel", 0, true)
    over("dock", 2, true)'
  [ "$status" -eq 0 ]
  [ "$output" = $'CTRL+V\nCTRL+V\nCTRL SHIFT+V\nCTRL SHIFT+V\nCTRL SHIFT+V' ] || { echo "$output"; false; }
}

@test "SUPER + O: the window pops out whole on any display, out of full screen too, and goes back" {
  run hypr '
    local keys, steps, window = {}, {}, nil
    local any = setmetatable({}, { __index = function(t) return t end, __call = function() return "something else" end })
    setmetatable(hl.dsp, { __index = function() return any end })
    hl.dsp.window = setmetatable({}, { __index = function(_, name)
      return function(t)
        t = t or {}
        local how = t.action or t.internal or (t.x and string.format("%gx%g", t.x, t.y))
        return how and name .. " " .. how or name
      end
    end })
    hl.dispatch = function(what) steps[#steps + 1] = what end
    hl.bind = function(combo, action) keys[combo] = action end
    hl.get_active_window = function() return window end
    require("default.hypr.keys.windows")
    local function pop(width, height, scale, transform, more)
      window = { mapped = true, fullscreen = 0, pinned = false,
        monitor = { width = width, height = height, scale = scale, transform = transform } }
      for key, value in pairs(more or {}) do window[key] = value end
      steps = {}
      keys["SUPER + O"]()
      print(table.concat(steps, ", "))
    end
    pop(3840, 2400, 2, 0)
    pop(2560, 1600, 2, 0)
    pop(1920, 1080, 1, 1)
    pop(3840, 2400, 2, 0, { fullscreen = 2 })
    pop(3840, 2400, 2, 0, { fullscreen = 2, pinned = true })'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = 'float enable, resize 1300x900, center, pin, alter_zorder
float enable, resize 1152x720, center, pin, alter_zorder
float enable, resize 972x900, center, pin, alter_zorder
fullscreen_state 0, float enable, resize 1300x900, center, pin, alter_zorder
fullscreen_state 0, pin, float disable' ] || { echo "$output"; false; }
}

# Two tiles side by side, and the edge between them, which is all Hyprland
# moves, between a tenth of the display and nine: to the right for +x, whichever
# of the two asks.
@test "SUPER + - and =: a window gets narrower and wider as the key says, on the left and on the right" {
  run hypr '
    local keys, edge, left, window = {}, 500, true, nil
    local any = setmetatable({}, { __index = function(t) return t end, __call = function() return "something else" end })
    setmetatable(hl.dsp, { __index = function() return any end })
    hl.dsp.window = setmetatable({ resize = function(t) return t or "the mouse" end }, { __index = function() return any end })
    hl.dispatch = function(by) edge = math.max(100, math.min(900, edge + by.x)) end
    hl.bind = function(combo, action) keys[combo] = action end
    hl.get_active_window = function() return window end
    window = setmetatable({ mapped = true, fullscreen = 0 }, { __index = function(_, name)
      if name == "size" then return { x = left and edge or 1000 - edge, y = 600 } end
    end })
    require("default.hypr.keys.windows")
    local function press(...)
      local sizes = {}
      for _, combo in ipairs({ ... }) do
        keys["SUPER + " .. combo]()
        sizes[#sizes + 1] = window.size.x
      end
      print(table.concat(sizes, " "))
    end
    for _, side in ipairs({ true, false }) do
      left, edge = side, 500
      press("code:20", "code:21", "ALT + code:21", "CTRL + code:20")
      -- As far as it goes, where it stays, and back.
      press("CTRL + code:20", "code:20", "code:21")
      press("CTRL + code:21", "CTRL + code:21", "CTRL + code:21", "code:21", "code:20")
    end
    window.fullscreen = 2
    press("code:20")'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = '400 500 525 225
100 100 200
500 800 900 900 800
400 500 525 225
100 100 200
500 800 900 900 800
800' ] || { echo "$output"; false; }
}

@test "the zoom key stops at the most Hyprland takes, 10" {
  run hypr '
    local keys, zoom = {}, 8
    hl.bind = function(combo, action) keys[combo] = action end
    hl.dsp.global = function() end
    hl.get_config = function() return zoom end
    hl.config = function(set) zoom = set.cursor.zoom_factor print(zoom) end
    require("default.hypr.keys.desktop")
    for _ = 1, 3 do keys["SUPER + CTRL + Z"]() end
    keys["SUPER + CTRL + ALT + Z"]()'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = $'9\n10\n10\n1' ]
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
    require("default.hypr.keys.capture")
    keys["PRINT"]()
    layers = { { namespace = "nova-background", mapped = false } }
    keys["PRINT"]()
    layers = { { namespace = "nova-bar", mapped = true }, { namespace = "nova-background", mapped = true } }
    keys["PRINT"]()'
  [ "$status" -eq 0 ]
  [ "$(grep -e '^dispatch' <<<"$output")" = $'dispatch nova-capture-screenshot\ndispatch nova-capture-screenshot\ndispatch global nova:screenshot' ]
}

@test "three fingers sideways move between workspaces under the fingers, and make no new one" {
  run hypr 'require("default.hypr.input")'
  [ "$status" -eq 0 ]
  [ "$(grep '^gesture ' <<<"$output")" = "gesture {action=workspace,direction=horizontal,fingers=3}" ]
  [[ $output == *"workspace_swipe_create_new=false"* ]]
}

@test "the swipe chosen in Settings is taken after yours, as your input.lua offers to take Nova's away, or after another of Settings'" {
  local fingers
  sed -n 's/^-- \(hl\.gesture(.*"unset" })\)$/\1/p' "$REPO_ROOT/data/skel/.config/nova/hypr/input.lua" >"$MINE/input.lua"
  [ -s "$MINE/input.lua" ]
  for fingers in 0 3 4; do
    write_file "$TOGGLES/input-settings.lua" "nova.swipe(3) nova.swipe(4) nova.swipe($fingers)"$'\n'
    run verify
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    write_file "$TOGGLES/input-settings.lua" "nova.swipe($fingers)"$'\n'
    run verify
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  done
}

@test "Caps Lock is Caps Lock: Nova's input settings remap no key" {
  run hypr 'require("default.hypr.input")'
  [ "$status" -eq 0 ]
  options=$(grep -o 'kb_options=[^,}]*' <<<"$output")
  [ -n "$options" ]
  [[ $options != *caps* && $options != *compose* && $options != *shift:* ]]
}

# Escape for dictation and the region picker's keys live while their layer is
# up: slurp opens one per display, and the keys go when the last one closes.
# The closing layer is still listed, unmapped, as its event fires.
@test "keys bound while a layer is up go with the last of its layers" {
  run hypr '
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

# A Hyprland with data/hypr/typing.lua and the keys of <file>..., the shell's
# background on screen and two windows, which says what it is asked for. <lua>
# has press(keys), which runs what they are bound to; type_key(code), one pressed,
# which is "below" where no one keeps it; down, the keys held; show and hide, a
# layer put on screen and taken off; late(), the time after which no key is kept.
typing() { # lua file...
  hypr '
    local bound, layers, listener, submap, making = {}, { ["nova-background"] = true }, nil, os.getenv("SUBMAP") or "", nil
    down = {}
    hl.bind = function(keys, run, options)
      if making then
        assert(making == "nova:typing" and keys == "catchall" and options.ignore_mods, "not every key is kept")
        making = "made"
      else
        bound[keys] = bound[keys] or {}
        table.insert(bound[keys], run)
      end
    end
    hl.define_submap = function(name, make) making = name make() assert(making == "made") making = nil end
    hl.get_current_submap = function() return submap end
    hl.on = function(event, run)
      assert(event == "input.keyboard.key")
      listener = run
      return { remove = function() listener = nil end }
    end
    hl.timer = function(run, when) assert(when.type == "oneshot" and when.timeout <= 1000) late = run end
    hl.is_key_down = function(key) return down[key] or false end
    hl.get_layers = function(filter) return { { mapped = layers[filter.namespace] or false } } end
    hl.get_devices = function()
      return { { type = "pointer" }, { type = "keyboard", caps_lock = true }, { type = "keyboard", main = true, num_lock = true, caps_lock = false } }
    end
    hl.get_windows = function() return { { xwayland = true, address = "an X11 window" }, { address = "a window" } } end
    hl.dispatch = function(run) if type(run) == "function" then run() end end
    hl.dsp.global = function(name) return function() print(name) end end
    hl.dsp.submap = function(name) return function() submap = name == "reset" and "" or name print("submap " .. name) end end
    hl.dsp.send_key_state = function(key)
      return function() print(key.state .. " [" .. key.mods .. "] " .. key.key .. (key.window and " in " .. key.window.address or "")) end
    end
    function press(keys) for _, run in ipairs(bound[keys]) do hl.dispatch(run) end end
    function type_key(code)
      if listener then listener(code, 0, 1) listener(code, 0, 0) end
      if submap ~= "nova:typing" then print("below " .. code) end
    end
    function show(layer) layers[layer] = true end
    function hide(layer) layers[layer] = nil end
    require("default.hypr.typing")
    for file in ("'"${*:2}"'"):gmatch("%S+") do require("default.hypr.keys." .. file) end
    '"$1"
}

@test "what is typed right after the menu's key is kept from the window below, and goes into the menu's field" {
  run typing '
    press("SUPER + SPACE")
    type_key(54)
    down.Shift_R = true type_key(50) type_key(38) down.Shift_R = nil
    -- A shortcut, and nothing typed.
    down.Super_L = true type_key(55) down.Super_L = nil
    nova.give_keys()
    type_key(36)
    show("nova-menu")
    print("the field has the keyboard")
    nova.give_keys()
    type_key(39)
    nova.give_keys()
    late()' desktop
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  # Each with Num Lock, as it is; and then the field is given the keyboard
  # anew, as the keys sent took Num Lock and the layout from it.
  [ "$output" = 'submap nova:typing
nova:menu-root
the field has the keyboard
submap reset
down [MOD2] code:54
up [MOD2] code:54
down [SHIFT MOD2] code:50
up [SHIFT MOD2] code:50
down [SHIFT MOD2] code:38
up [SHIFT MOD2] code:38
down [MOD2] code:36
up [MOD2] code:36
up [] code:8 in a window
below 39' ] || { echo "$output"; false; }
}

@test "keys are kept for a second at most, and not without a shell or with the menu open" {
  run typing '
    press("SUPER + SPACE")
    type_key(54)
    late()
    type_key(38)
    print("open") show("nova-menu")
    press("SUPER + SPACE")
    type_key(54)
    print("no shell") hide("nova-menu") hide("nova-background")
    press("SUPER + SPACE")
    type_key(54)' desktop
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = 'submap nova:typing
nova:menu-root
submap reset
below 38
open
nova:menu-root
below 54
no shell
nova:menu-root
below 54' ] || { echo "$output"; false; }
}

@test "a config read again while keys are kept lets them go" {
  SUBMAP=nova:typing run typing 'type_key(38)'
  [ "$output" = $'submap reset\nbelow 38' ] || { echo "$output"; false; }
  SUBMAP=mine run typing 'type_key(38)'
  [ "$output" = 'below 38' ] || { echo "$output"; false; }
}

@test "where the key opened nothing, the shell has the keys go on to the window at once" {
  run typing '
    press("SUPER + CTRL + code:18")
    type_key(54)
    nova.drop_keys()
    type_key(38)
    nova.drop_keys()' desktop
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = 'submap nova:typing
nova:panel-right-9
submap reset
below 38' ] || { echo "$output"; false; }
}

@test "every key that opens something to type in, or a panel, keeps what is typed next for it" {
  run typing '
    for keys, layer in pairs({
      ["SUPER + SPACE"] = "nova-menu", ["SUPER + SHIFT + code:201"] = "nova-menu", ["SUPER + ALT + SPACE"] = "nova-menu",
      ["SUPER + ESCAPE"] = "nova-menu", ["CTRL + ALT + DELETE"] = "nova-menu", ["SUPER + CTRL + O"] = "nova-menu", ["SUPER + K"] = "nova-menu", ["SUPER + CTRL + C"] = "nova-menu",
      ["SUPER + CTRL + E"] = "nova-emojis", ["SUPER + CTRL + V"] = "nova-clipboard",
      ["SUPER + CTRL + SPACE"] = "nova-image-picker", ["SUPER + SHIFT + CTRL + SPACE"] = "nova-image-picker",
      ["XF86Favorites"] = "nova-menu", ["XF86NotificationCenter"] = "nova-keyboard-panel", ["XF86Display"] = "nova-keyboard-panel",
      ["SUPER + B"] = "nova-keyboard-panel", ["SUPER + SHIFT + ALT + comma"] = "nova-keyboard-panel",
      ["SUPER + CTRL + A"] = "nova-keyboard-panel", ["SUPER + CTRL + B"] = "nova-keyboard-panel", ["SUPER + CTRL + W"] = "nova-keyboard-panel",
      ["SUPER + CTRL + P"] = "nova-keyboard-panel", ["SUPER + CTRL + D"] = "nova-keyboard-panel", ["SUPER + CTRL + ALT + D"] = "nova-keyboard-panel",
      ["SUPER + CTRL + ALT + W"] = "nova-keyboard-panel", ["SUPER + CTRL + code:10"] = "nova-keyboard-panel", ["SUPER + CTRL + code:18"] = "nova-keyboard-panel",
    }) do
      local sent, say = 0, print
      print = function(line) if line:match("^down") then sent = sent + 1 end end
      press(keys) type_key(38) show(layer) nova.give_keys() hide(layer)
      print = say
      if sent ~= 1 then print(keys) end
    end
    print("done")' desktop clipboard capture
  [ "$output" = done ] || { echo "$output"; false; }
}

@test "no key of the shell's menus and panels is without that, a new one neither" {
  run typing '
    local say, found = print, 0
    for keys in pairs(bound) do
      local said = ""
      print = function(line) said = said .. line .. "\n" end
      pcall(press, keys)
      if late then late() late = nil end
      print = say
      for _, opens in ipairs({ "nova:menu%-", "nova:panel%-", "nova:bar%-keys", "nova:notification%-history" }) do
        if said:match(opens) then
          found = found + 1
          if not said:match("^submap nova:typing\n") then print(keys .. " has no field (nova.bind, data/hypr/lib.lua)") end
        end
      end
    end
    print(found > 25 and "done" or "only " .. found)' desktop
  [ "$output" = done ] || { echo "$output"; false; }
}

# ------------------------------------------------------------------ the rules

rules() { hypr 'require("default.hypr.rules")'; }

@test "the shell's windows float in the middle of the screen at the size they ask for" {
  rule=$(rules | grep -F 'org\.quickshell')
  # The welcome on every workspace too.
  [ "$rule" = 'window_rule {center=true,float=true,match={class=org\.quickshell}}
window_rule {match={class=org\.quickshell,title=Welcome to Nova},pin=true}' ]
}

# Tiled, it filled the first screen a new person saw of Nova.
@test "CachyOS's own welcome, which starts with the session, floats at the size it asks for" {
  rules | grep -qxF 'window_rule {center=true,float=true,match={class=(org\.cachyos\.|cachyos-)hello}}'
}

# It comes before there is a document, whose dialog it would be: tiled, it
# filled the screen. The documents' own are libreoffice-writer and the like.
@test "LibreOffice's question about a text file floats, and its documents do not" {
  rule=$(rules | sed -n 's/^window_rule {center=true,float=true,match={class=\(.*soffice.*\)}}$/\1/p')
  grep -qxE -- "$rule" <<<soffice
  fails grep -qxE -- "$rule" <<<libreoffice-calc
}

# As large as it asks to be, it covered the bar at 125 %.
@test "LibreOffice's file dialogs are of a good size, and its questions as large as they ask" {
  title=$(rules | sed -n 's/^window_rule {match={class=(soffice|libreoffice-\.\*),title=\(.*\)},tag=+floating-window}$/\1/p')
  grep -qxE -- "$title" <<<Open
  grep -qxE -- "$title" <<<'Save As'
  fails grep -qxE -- "$title" <<<'Save Document?'
  fails grep -qxE -- "$title" <<<'Text Import - [Prices.csv]'
}

# Chrome's first windows, its terms of service and its welcome, come before
# Chrome has named itself: a window with no app ID.
@test "a window that names no app floats in the middle, and nothing is tiled by a rule" {
  rules=$(rules)
  grep -qxF 'window_rule {center=true,float=true,match={class=^$,xwayland=false}}' <<<"$rules"
  # A browser's dialogs ask to float: a parent, a fixed size.
  fails grep -q 'tile=true' <<<"$rules"
}

@test "a browser's sharing bar goes out of sight, and no page with a title like it" {
  title=$(rules | sed -n 's/^window_rule {match={title=\(.*\)},workspace=special silent}$/\1/p')
  [ -n "$title" ]
  for bar in 'meet.google.com is sharing your screen.' 'meet.google.com is sharing your screen with audio.' \
    'Chromium is sharing a window.' 'meet.google.com is sharing a Chrome tab.'; do
    grep -qxE -- "$title" <<<"$bar" || { echo "$bar"; false; }
  done
  for page in 'Why is sharing hard? - Google Chrome' 'Who is sharing a window into your year — Mozilla Firefox'; do
    fails grep -qxE -- "$title" <<<"$page"
  done
}

@test "a game is one to variable refresh whatever it runs through, and keeps the screen on" {
  rules=$(rules)
  by_name=$(grep -F 'content=game,match={class=' <<<"$rules")
  [[ $by_name == *steam_app_* && $by_name == *'.+\.exe'* && $by_name == *'Minecraft.*'* && $by_name == *gamescope* && $by_name == *retroarch* ]]
  grep -qxF 'window_rule {idle_inhibit=fullscreen,match={content=game}}' <<<"$rules"
  run hypr 'require("default.hypr.behavior")'
  # Only for a full-screen game or video: some displays flicker as the rate changes.
  [[ $output == *vrr=3* ]]
}

# One without the tag is given Ctrl + V by SUPER + V, the clipboard and the emojis.
@test "every terminal is known as one, and no other app" {
  class=$(rules | sed -n 's/^window_rule {match={class=\(.*\)},tag=+terminal}$/\1/p')
  [ -n "$class" ]
  for terminal in Alacritty kitty com.mitchellh.ghostty foot org.wezfurlong.wezterm org.nova.terminal org.kde.konsole org.gnome.Console \
    org.gnome.Terminal org.gnome.Ptyxis com.system76.CosmicTerm xfce4-terminal mate-terminal deepin-terminal lxterminal qterminal terminator; do
    grep -qxE -- "$class" <<<"$terminal" || { echo "$terminal"; false; }
  done
  for other in org.kde.dolphin org.gnome.TextEditor footage; do
    fails grep -qxE -- "$class" <<<"$other"
  done
}

@test "blur is for terminals alone, and a shadow for what floats" {
  rules=$(rules)
  [ "$(grep -o '{match={[^}]*},no_blur=[a-z]*}' <<<"$rules")" = '{match={class=.*},no_blur=true}
{match={tag=terminal},no_blur=false}' ]
  [ "$(grep 'no_shadow' <<<"$rules")" = 'window_rule {match={float=false},no_shadow=true}' ]
}

@test "the shadow on a light theme's desktop is a lighter one" {
  theme
  sed -i 's/"121212" == /"light" == /' "$THEME"
  look | grep -qxF 'decoration.shadow.color=rgba(0000002e)'
  sed -i 's/"light" == /"dark" == /' "$THEME"
  look | grep -qxF 'decoration.shadow.color=rgba(00000066)'
}

# -------------------------------------------------------------------- motion

# Hyprland hides the bar for a window that takes the full screen: at once, if
# the bar has no animation, while the window is still on its way.
@test "the menu is there at once, and the bar fades" {
  at_once=$(rules | sed -n 's/^layer_rule .*namespace=\([^}]*\)}.*no_anim=true.*/\1/p')
  grep -Exq "$at_once" <<<nova-menu
  fails grep -Exq "$at_once" <<<nova-bar
}

# Windows move on a spring damped enough not to pass their place: an edge that
# overshoots its tile and comes back reads as a wobble. A spring has no length of
# its own: this is how long it takes to within a hundredth of the way, after
# which an edge only creeps.
@test "every animation's curve is one Hyprland has, of its kind; the windows' neither overshoots nor creeps" {
  run hypr '
    -- Made by Hyprland itself: a bezier "default" and "linear", a spring "default".
    local made = { bezier = { default = true, linear = true }, spring = { default = true } }
    local springs = {}
    -- The time a spring takes to stay within 1% of its place, in milliseconds.
    local function length(s)
      local place, speed, last, step = 0, 0, 0, 0.0001
      for i = 1, 20000 do
        speed = speed + (s.stiffness * (1 - place) - s.damping * speed) / s.mass * step
        place = place + speed * step
        if math.abs(1 - place) > 0.01 then last = i end
      end
      return last * step * 1000
    end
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
        assert(a.speed <= 2.5, a.leaf .. ": longer than 250 ms")
        print(a.leaf .. " " .. a.bezier .. " bezier")
      else
        assert(made.spring[a.spring or ""], a.leaf .. ": no spring " .. tostring(a.spring))
        local s = springs[a.spring]
        local ratio = s and s.damping / (2 * math.sqrt(s.stiffness * s.mass)) or 0
        print(a.leaf .. " " .. a.spring .. " " .. (ratio < 0.9 and "overshoots" or length(s) > 250 and "creeps" or "settles"))
      end
    end
    hl.config, hl.on = function() end, function() end
    require("default.hypr.look")'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  local leaf
  for leaf in windows windowsIn; do
    # The last word on a leaf is Hyprland's: a spring damped to 0.9 of
    # critical or more, which passes its place by about 0.15% of the way at
    # most (Hyprland's own spring, "default", by 1.7%).
    grep -E "^$leaf " <<<"$output" | tail -1 | grep -q ' settles$' || { echo "$leaf: $(grep -E "^$leaf " <<<"$output" | tail -1)"; false; }
  done
}

# Hyprland starts a spring from rest wherever the fingers let go: what followed
# them at speed would stand still, and set off again. A curve that is fast from
# its first frame carries the workspace on.
@test "a workspace let go in a swipe goes on, and does not set off again from rest" {
  run hypr '
    local curves, workspaces = {}, nil
    hl.curve = function(name, curve) curves[name] = curve end
    hl.animation = function(spec) if spec.leaf == "workspaces" then workspaces = spec end end
    hl.config, hl.on = function() end, function() end
    require("default.hypr.look")
    local curve = assert(curves[workspaces.bezier or ""], "a spring starts from rest")
    local first = curve.points[1]
    print(first[2] / first[1] >= 2 and "goes on" or "starts slowly")'
  [ "$status" -eq 0 ] && [ "$output" = "goes on" ] || { echo "$output"; false; }
}

# look.lua with a stand-in that notes the animation workspaces have, its
# handlers, and its timers, which run when the test says.
MOTION='
  local workspaces, handlers, timers, held = nil, {}, {}, false
  hl.curve, hl.config = function() end, function() end
  hl.animation = function(spec) if spec.leaf == "workspaces" then workspaces = spec end end
  hl.on = function(event, run) handlers[event] = run end
  hl.timer = function(run, when) timers[#timers + 1] = run end
  hl.is_key_down = function(key) return held and key == "Super_L" end
  hl.dispatch = function(what) print(what) end
  hl.dsp.window = { set_prop = function(p) return p.window.address .. " " .. p.prop .. "=" .. p.value end }
  require("default.hypr.look")
  local function shown() print(workspaces.enabled and workspaces.style or "at once") end
  local function later() for _, run in ipairs(timers) do run() end timers = {} end'

@test "a workspace is there at once for a key, and glides for a swipe or a click" {
  run hypr "$MOTION"'
    handlers["workspace.active"]()
    shown()
    held = true
    handlers["workspace.active"]()
    handlers["workspace.active"]()
    shown()
    -- The first key press ends while the second still shows: still at once.
    timers[1]()
    shown()
    later()
    shown()
    -- Yours, set after.
    hl.animation({ leaf = "workspaces", enabled = true, speed = 5, bezier = "default", style = "fade" })
    handlers["workspace.active"]()
    later()
    shown()'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(paste -sd, <<<"$output")" = "slide,at once,at once,slide,fade" ]
}

@test "a workspace animation turned off by you stays off after a key" {
  run hypr "$MOTION"'
    hl.animation({ leaf = "workspaces", enabled = false })
    held = true
    handlers["workspace.active"]()
    later()
    shown()'
  [ "$output" = "at once" ]
}

# foot empties its window before closing it: Hyprland would fade out a frame
# with nothing in it.
@test "a terminal closes at once, and every other window fades" {
  run hypr "$MOTION"'
    for address, class in ipairs({ "foot", "org.codeberg.dnkl.foot", "org.nova.terminal", "TUI.float", "kitty", "firefox" }) do
      handlers["window.close"]({ address = address, class = class })
    end
    handlers["window.close"]({ address = 7 })'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = $'1 no_anim=1\n2 no_anim=1\n3 no_anim=1\n4 no_anim=1' ]
}

# ------------------------------------------------------- the session's start

# The session's start (autostart.lua), with the displays Hyprland came up with,
# each name:scale or name:scale:off: prints what it sets and runs, in order.
session_start() { # display...
  DISPLAYS="$*" lua -e '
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
  unset GDK_SCALE J2D_UISCALE
  run session_start eDP-1:2 DP-1:1
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "env J2D_UISCALE=2" ]
  [ "${lines[1]}" = "exec nova-session-ready" ]
  # The shell waits for nothing, and least of all for a hook of yours: the
  # apps' part of the theme only once the bar is up, which it would slow.
  [ "${lines[2]}" = "exec nova-launch-shell" ]
  [ "${lines[4]}" = "exec sleep 2 && { nova-theme-apply; nova-theme refresh; }" ]
  [[ $output != *GDK_SCALE* ]]
}

@test "start: the scale is rounded, set only from 2, and the largest display's without a panel on" {
  unset GDK_SCALE J2D_UISCALE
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

@test "start: a J2D_UISCALE or GDK_SCALE of yours is kept, and a failure finding the scale costs nothing else" {
  unset GDK_SCALE J2D_UISCALE
  J2D_UISCALE=1 run session_start eDP-1:2
  [[ $output != *"env J2D_UISCALE"* ]]
  GDK_SCALE=1 run session_start eDP-1:2
  [[ $output != *"env J2D_UISCALE"* ]]
  [[ $output != *"env GDK_SCALE"* ]]
  [[ $output == *"exec nova-launch-shell"* ]]
  BROKEN=1 run session_start eDP-1:2
  [ "$status" -eq 0 ]
  [[ $output != *"env J2D_UISCALE"* ]]
  [[ $output == *"exec nova-launch-shell"* ]]
}

# From the login screen to the shell's first frame (login.lua).
@test "before the shell is there the screen has the picture's colour, else the theme's" {
  ground() { hypr 'require("default.hypr.login")' | sed -n 's/^config {misc={background_color=\(.*\)}}$/\1/p'; }
  [ "$(ground)" = 'rgb(000000)' ]
  write_file "$(dirname "$THEME")/colors.toml" $'accent = "#89b4fa"\nbackground = "#1e1e2e"\n'
  [ "$(ground)" = 'rgb(1e1e2e)' ]
  local copy
  copy=$(dirname "$(dirname "$THEME")")/backdrop.ppm
  printf 'P6\n# 0123456789abcdef\n# ground #183040\n1 1\n255\n\x10\x20\x30' >"$copy"
  [ "$(ground)" = 'rgb(183040)' ]
  # An earlier Nova's.
  printf 'P6\n# 0123456789abcdef\n1 1\n255\n\x10\x20\x30' >"$copy"
  [ "$(ground)" = 'rgb(1e1e2e)' ]
}

@test "the pointer comes with the desktop's picture, or five seconds after without one, and a reload leaves it" {
  local login='
    local handlers, late = {}
    hl.on = function(event, callback) handlers[event] = callback end
    hl.timer = function(callback, options) late = callback; print("in " .. options.timeout) end
    hl.get_monitors = function() return DISPLAYS end
    local config = hl.config
    hl.config = function(t) if t.cursor then config(t) end end
    require("default.hypr.login")
  '
  run hypr "DISPLAYS = {} $login"'
    handlers["hyprland.start"]()
    handlers["layer.opened"]({ namespace = "some-app" })
    print("the picture")
    handlers["layer.opened"]({ namespace = "nova-background" })
    handlers["layer.opened"]({ namespace = "nova-background" })
    late()'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = $'config {cursor={invisible=true}}\nin 5000\nthe picture\nconfig {cursor={invisible=false}}' ]
  run hypr "DISPLAYS = {} $login"' handlers["hyprland.start"](); late()'
  [ "${lines[2]}" = 'config {cursor={invisible=false}}' ]
  run hypr "DISPLAYS = { {} } $login"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# The graphics cards of a computer, each <vendor> or <vendor>:boot, and what the
# environment gets for video and GLX.
cards() { # card...
  local card=0 each
  rm -rf "$SCRATCH/drm"
  for each; do
    write_file "$SCRATCH/drm/card$card/device/vendor" "0x${each%:*}"$'\n'
    write_file "$SCRATCH/drm/card$card/device/boot_vga" "$([[ $each == *:boot ]] && echo 1 || echo 0)"$'\n'
    card=$((card + 1))
  done
  NOVA_DRM=$SCRATCH/drm hypr 'require("default.hypr.env")' | sed -n 's/^env __GLX_VENDOR_LIBRARY_NAME //p'
}

@test "GLX and video go to NVIDIA only where its card drives the display" {
  [ "$(cards 10de:boot)" = nvidia ]
  # A laptop with two: the one the firmware drew its boot screen on.
  [ -z "$(cards 10de 8086:boot)" ]
  [ "$(cards 1002 10de:boot)" = nvidia ]
  # None says so: the first.
  [ "$(cards 10de 8086)" = nvidia ]
  [ -z "$(cards 1002)" ]
  [ -z "$(cards)" ]
}

# The session's environment is uwsm's (data/session/uwsm/env-nova). A DE here
# has xdg-open open JSON and source files in nothing, and with GTK_USE_PORTAL
# GTK in the shell waits on the portal with no time limit, and the lock screen
# with it.
@test "Hyprland adds the cursor and the card's video to the environment, and nothing else" {
  write_file "$SCRATCH/drm/card0/device/vendor" $'0x10de\n'
  NOVA_DRM=$SCRATCH/drm run hypr 'require("default.hypr.env")'
  [ "$status" -eq 0 ]
  grep -q '^env XCURSOR_SIZE 24$' <<<"$output"
  fails grep -vE '^env (XCURSOR_(SIZE|THEME)|HYPRCURSOR_(SIZE|THEME)|NOVA_CURSOR|__GLX_VENDOR_LIBRARY_NAME|LIBVA_DRIVER_NAME) ' \
    <(grep '^env ' <<<"$output")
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
  run hypr 'require("default.hypr.behavior")'
  [[ $output == *allow_session_lock_restore=true* ]]
}
