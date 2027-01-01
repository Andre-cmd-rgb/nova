#!/usr/bin/env bats

# Displays plugged in and taken away (data/hypr/displays.lua), against a
# stand-in for Hyprland's Lua API: plug() and unplug() do what Hyprland does
# and run the handlers the config gave hl.on() as it would. It keeps the rules
# as Hyprland does, and lays the displays out by them (lay_out), noting any
# two that cover each other.

load ../test_helper

setup() {
  setup_scratch
  export HOME=$SCRATCH/home NOVA_PATH=$SCRATCH/nova
  mkdir -p "$NOVA_PATH/default" "$HOME/.config/nova/hypr"
  ln -s "$REPO_ROOT/data/hypr" "$NOVA_PATH/default/hypr"
  SETTINGS=$HOME/.local/state/nova/toggles/hypr/display-settings.lua
  lenovo="desc:Lenovo Group Limited L27h-4A UPHTD4K5" dell="desc:Dell Inc. DELL U2723QE 1111"
}

teardown() { teardown_scratch; }

# What Settings keeps (nova monitor), written as it writes it: rule <output>
# <mode> <position> <scale> [turn], where "" is a display it did not arrange,
# and arrangement <match> <position>...
rule() {
  printf 'hl.monitor({ output = "%s", disabled = false, mode = "%s", %sscale = %s, transform = %s })\n' \
    "$1" "$2" "${3:+position = \"$3\", }" "$4" "${5:-0}"
}
arrangement() {
  printf 'nova.displays.arrangement({'
  while (($#)); do printf ' ["%s"] = "%s",' "$1" "$2"; shift 2; done
  printf ' })\n'
}
settings() { write_file "$SETTINGS" "$(cat)"; }

# Runs hypr, which must not fail, and says what differs from <expected>.
gives() { # lua expected
  run hypr "$1"
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [ "$output" = "$2" ] || { diff <(echo "$2") <(echo "$output"); return 1; }
}

# Runs a Lua chunk after the stand-in hl and Nova's bootstrap.
hypr() { # lua
  XDG_RUNTIME_DIR=$SCRATCH/run HYPRLAND_INSTANCE_SIGNATURE=${INSTANCE:-one} lua -e '
    monitors, workspaces, handlers, rules, order, events, sent = {}, {}, {}, {}, {}, {}, 0
    -- The rule Hyprland goes by for display <d>: the last made that names
    -- it, by its connector or the start of its description, else the
    -- catch-all.
    function rule_for(d)
      for i = #order, 1, -1 do
        local o = tostring(order[i])
        local want = o:sub(1, 5) == "desc:" and o:sub(6)
        if (want and (d.description or ""):sub(1, #want) == want) or (not want and o ~= "" and o == d.name) then
          return rules[order[i]]
        end
      end
      return rules[""] or {}
    end
    -- Hyprland lays the displays on out by the rules it holds: each with a
    -- place of its own there, then the rest ("auto") right of all before,
    -- at the top. Two that cover each other are noted in <covered>, with
    -- <when>. plug() and unplug() lay out as Hyprland does: as a display
    -- comes, by the rules held then, and once the config has settled it.
    -- Its scale and size as Hyprland gives them (Monitor.cpp,
    -- applyMonitorRule): the rule says the scale as text, read as a float
    -- ("auto": 2 above 200 pixels to the inch, 1.5 above 140, else 1); one
    -- that does not divide the mode into whole pixels moves to the nearest
    -- 1/120 step that does, the size rounded.
    covered = {}
    local function f32(x) return (string.unpack("f", string.pack("f", x))) end
    local function clean(w, h, s) return w / s == math.floor(w / s) and h / s == math.floor(h / s) end
    function scale_of(d, w, h, given)
      local auto = given == nil or tostring(given):sub(1, 4) == "auto"
      local s
      if auto then
        local ppi = math.sqrt(w ^ 2 + h ^ 2) / math.sqrt((d.physical_width / 25.4) ^ 2 + (d.physical_height / 25.4) ^ 2)
        s = ppi > 200 and 2 or ppi > 140 and 1.5 or 1
      else
        s = f32(tonumber(tostring(given)))
      end
      if clean(w, h, s) then return s end
      local search = math.floor(s * 120 + 0.5)
      if clean(w, h, search / 120) then return f32(search / 120) end
      for i = 1, 89 do
        if clean(w, h, (search + i) / 120) then return f32((search + i) / 120) end
        if clean(w, h, (search - i) / 120) then return f32((search - i) / 120) end
      end
      error("no scale for " .. d.name)
    end
    function lay_out(when)
      local boxes, auto, right = {}, {}, 0
      for _, d in ipairs(monitors) do
        local r = rule_for(d)
        if d.enabled ~= false and r.disabled ~= true and (r.mirror or "") == "" then
          local w, h = tostring(r.mode or ""):match("^(%d+)x(%d+)")
          if not w and r.mode == "preferred" and d.available_modes[1] then w, h = d.available_modes[1].width, d.available_modes[1].height end
          w, h = tonumber(w) or d.width, tonumber(h) or d.height
          local scale = scale_of(d, w, h, r.scale)
          if (tonumber(r.transform) or 0) % 2 == 1 then w, h = h, w end
          local box = { name = d.name, w = math.floor(w / scale + 0.5), h = math.floor(h / scale + 0.5) }
          local x, y = tostring(r.position or ""):match("^(%-?%d+)x(%-?%d+)$")
          if x then
            box.x, box.y = tonumber(x), tonumber(y)
            right = math.max(right, box.x + box.w)
            boxes[#boxes + 1] = box
          else
            auto[#auto + 1] = box
          end
        end
      end
      for _, box in ipairs(auto) do
        box.x, box.y, right = right, 0, right + box.w
        boxes[#boxes + 1] = box
      end
      for i = 1, #boxes do
        for j = i + 1, #boxes do
          local a, b = boxes[i], boxes[j]
          if a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h then
            covered[#covered + 1] = when .. ": " .. a.name .. " and " .. b.name .. " at " .. a.x .. "x" .. a.y .. ", " .. b.x .. "x" .. b.y
          end
        end
      end
      placed = boxes
    end
    -- The displays the pointer cannot get to from the first: it crosses where
    -- the edges of two meet, and not at a corner.
    function apart()
      local near, far = { table.remove(placed, 1) }, placed
      for _, a in ipairs(near) do
        for i = #far, 1, -1 do
          local b = far[i]
          local across = math.min(a.x + a.w, b.x + b.w) - math.max(a.x, b.x)
          local down = math.min(a.y + a.h, b.y + b.h) - math.max(a.y, b.y)
          if math.min(across, down) >= 0 and math.max(across, down) > 0 then near[#near + 1] = table.remove(far, i) end
        end
      end
      for _, b in ipairs(far) do print("out of reach: " .. b.name) end
    end
    function fire(event, ...)
      for _, fn in ipairs(handlers[event] or {}) do fn(...) end
    end
    function find(name)
      for _, d in ipairs(monitors) do if d.name == name then return d end end
    end
    -- Workspace <id> moved to the display named <to>, as Hyprland tells it.
    function move(id, to)
      for _, w in ipairs(workspaces) do
        if tostring(w.id) == tostring(id) and w.monitor ~= find(to) then
          w.monitor = find(to)
          fire("workspace.move_to_monitor", w, w.monitor)
        end
      end
    end
    -- Workspace <id> on the display named <on>; shown there with <shown>.
    function ws(id, on, shown)
      local w = { id = id, name = tostring(id), monitor = find(on) }
      workspaces[#workspaces + 1] = w
      if shown then w.monitor.active_workspace = w end
      return w
    end
    function forget(id)
      for i, w in ipairs(workspaces) do
        if tostring(w.id) == tostring(id) then
          table.remove(workspaces, i)
          -- Told from its destructor: nothing left to read.
          fire("workspace.removed", {})
          return
        end
      end
    end
    hl = setmetatable({
      -- Kept as Hyprland keeps it: the rule made before for that output, with
      -- the keys this one names changed, now the last.
      monitor = function(spec)
        sent = sent + 1
        local rule = rules[spec.output] or {}
        for k, v in pairs(spec) do rule[k] = v end
        rules[spec.output] = rule
        for i = #order, 1, -1 do
          if order[i] == spec.output then table.remove(order, i) end
        end
        order[#order + 1] = spec.output
      end,
      on = function(event, fn)
        handlers[event] = handlers[event] or {}
        table.insert(handlers[event], fn)
      end,
      get_monitors = function() return monitors end,
      get_active_monitor = function() return focused end,
      get_active_window = function() return window end,
      exec_cmd = function(command) print("exec " .. command) end,
      timer = function(fn) fn() end,
      get_workspaces = function() return workspaces end,
      dsp = { workspace = { move = function(t) return { move = t } end }, event = function(e) return { event = e } end,
        focus = function(t) return { focus = t } end, cursor = { move = function(at) return { pointer = at } end } },
      get_cursor_pos = function() return { x = 960, y = 600 } end,
      dispatch = function(d)
        if d.pointer then
          print("pointer to " .. d.pointer.x .. "," .. d.pointer.y)
          return
        end
        -- An event on the socket of Hyprland (custom>>...), kept in <events>.
        if d.event then
          events[#events + 1] = d.event
          return
        end
        if d.focus then
          print(d.focus.window and "keys to the " .. d.focus.window.title or "go to workspace " .. d.focus.workspace)
          return
        end
        print("move " .. d.move.workspace .. " to " .. d.move.monitor)
        move(d.move.workspace, d.move.monitor)
      end,
    }, { __index = function() return function() end end })
    -- A display as Hyprland has it: modes "WxH@rate", the preferred one first.
    function display(name, description, mm, modes, extra)
      local d = { name = name, description = description, physical_width = mm[1], physical_height = mm[2],
        available_modes = {}, enabled = true }
      function d:set_workspace(w)
        print("show " .. w .. " on " .. self.name)
      end
      for i, mode in ipairs(modes) do
        local w, h, r = mode:match("^(%d+)x(%d+)@([%d.]+)$")
        d.available_modes[i] = { width = tonumber(w), height = tonumber(h), refresh_rate = tonumber(r), preferred = i == 1 }
      end
      d.width, d.height = d.available_modes[1].width, d.available_modes[1].height
      for k, v in pairs(extra or {}) do d[k] = v end
      return d
    end
    function plug(d)
      monitors[#monitors + 1] = d
      lay_out("plugged " .. d.name)
      fire("monitor.added", d)
      lay_out("settled " .. d.name)
    end
    -- As Hyprland: the display is off, its workspaces go to the first other
    -- display on, the config is told, and only then is it off the list.
    function unplug(name)
      local d = find(name)
      d.enabled = false
      local backup
      for _, o in ipairs(monitors) do
        if o ~= d and o.enabled ~= false then backup = o break end
      end
      for _, w in ipairs(workspaces) do
        if w.monitor == d and backup then
          w.monitor = backup
          fire("workspace.move_to_monitor", w, backup)
        end
      end
      fire("monitor.removed", d)
      for i, o in ipairs(monitors) do
        if o == d then table.remove(monitors, i) end
      end
      lay_out("unplugged " .. name)
    end
    -- Showing the picture of another display, or its own again, by its rule. Each
    -- workspace goes to the first other display on, and where the one in view
    -- goes a new one comes first.
    function mirroring(d, yes)
      local backup
      for _, o in ipairs(monitors) do
        if o ~= d and o.enabled ~= false then backup = o break end
      end
      for _, w in ipairs(yes and { table.unpack(workspaces) } or {}) do
        if w.monitor == d then
          if d.active_workspace == w then
            local gap = ws(9, d.name, true)
            fire("workspace.created", gap)
            fire("workspace.active", gap)
          end
          w.monitor = backup
          fire("workspace.move_to_monitor", w, backup)
        end
      end
      if yes then d.active_workspace = nil end
      d.is_mirror = yes
      fire("monitor.layout_changed")
    end
    -- Off by its rule, or on again, as Hyprland then has it.
    function off(d) d.enabled = false; fire("monitor.removed", d); lay_out(d.name .. " off") end
    function on(d) lay_out(d.name .. " comes on"); d.enabled = true; fire("monitor.added", d); lay_out(d.name .. " on") end
    -- The config as hyprland.lua loads it, with <mine> for monitors.lua.
    function load_config(mine)
      require("default.hypr.lib")
      require("default.hypr.displays")
      load(mine or [[hl.monitor({ output = "", mode = "preferred", position = "auto", scale = "auto" })]])()
      require("default.hypr.toggles")
      lay_out("loaded")
    end
    -- Each display on <what>: how Hyprland has it now, any two that were ever
    -- one over the other, and any the pointer cannot get to.
    function now(what)
      lay_out(what)
      for _, d in ipairs(monitors) do
        local r = rule_for(d)
        print(what .. " " .. d.name .. ": " .. (r.disabled == true and "off"
          or r.mode .. " at " .. r.position .. ", " .. string.format("%g", r.scale) .. (r.transform and r.transform > 0 and ", turned " .. r.transform or "")))
      end
      if #covered > 0 then print("covered " .. table.concat(covered, "; ")) end
      covered = {}
      apart()
    end
    -- Displays of the kinds the tests plug in.
    l27h = function() return display("DP-5", "Lenovo Group Limited L27h-4A UPHTD4K5", { 597, 336 },
      { "2560x1440@59.951", "2560x1440@99.946", "2560x1440@74.78", "1920x1080@99.93", "1920x1080@60" }) end
    panel = function() return display("eDP-1", "LG Display 0x06AA", { 344, 215 }, { "3840x2400@60" }) end
    dell = function(name) return display(name or "DP-2", "Dell Inc. DELL U2723QE 1111", { 597, 336 }, { "3840x2160@60" }) end
    LENOVO, DELL = "desc:Lenovo Group Limited L27h-4A UPHTD4K5", "desc:Dell Inc. DELL U2723QE 1111"
    local plain = require
    require = function(name)
      if not name:find("*", 1, true) then return plain(name) end
      for file in io.popen("ls " .. name .. " 2>/dev/null"):lines() do dofile(file) end
    end
    dofile(os.getenv("NOVA_PATH") .. "/default/hypr/bootstrap.lua")
  ' -e "$1" </dev/null
}

# ------------------------------------------------- its best mode and scale

@test "a display no rule names comes at its best refresh and the scale for its size, and stays so when another comes" {
  # Hyprland's own "preferred" would run the L27h-4A at 60 Hz.
  gives 'monitors = { panel() }
    load_config()
    now("loaded")
    plug(l27h())
    now("plugged")' 'loaded eDP-1: preferred at auto, 2
plugged eDP-1: preferred at auto, 2
plugged DP-5: 2560x1440@99.95 at auto, 1'
}

@test "the login screen has each display at the scale and the rate the session gives it, and the keys as one goes" {
  sed "s,/usr/share/nova,$NOVA_PATH,g" "$REPO_ROOT/data/session/greeter/greeter-hyprland.lua" >"$SCRATCH/greeter.lua"
  gives "dofile('$SCRATCH/greeter.lua')
    plug(display('eDP-1', 'AU Optronics 0xD291', { 286, 179 }, { '1920x1200@60' }))
    plug(l27h())
    now('login')" 'login eDP-1: preferred at auto, 1.25
login DP-5: 2560x1440@99.95 at auto, 1'
  # As whoever logged in last set one (nova-greeter-session), the others as before.
  mkdir -p "$SCRATCH/run/nova-greeter"
  printf '1920x1200@60\t1\t0\teDP-1\nnot a line\n' >"$SCRATCH/run/nova-greeter/displays"
  gives "dofile('$SCRATCH/greeter.lua')
    plug(display('eDP-1', 'AU Optronics 0xD291', { 286, 179 }, { '1920x1200@60' }))
    plug(l27h())
    now('chosen')" 'chosen eDP-1: 1920x1200@60 at auto, 1
chosen DP-5: 2560x1440@99.95 at auto, 1'
  rm -r "$SCRATCH/run/nova-greeter"
  # Hyprland leaves the keys nowhere until the pointer moves.
  gives "monitors = { panel(), l27h() }
    dofile('$SCRATCH/greeter.lua')
    unplug('DP-5')" 'pointer to 960,600'
}

@test "a rule for a display wins, by its connector or its description, and another of its model gets its own" {
  rule "$lenovo" 2560x1440@74.78 0x0 1.25 | settings
  gives 'monitors = { l27h(), dell() }
    load_config([[
      hl.monitor({ output = "", mode = "preferred", position = "auto", scale = "auto" })
      hl.monitor({ output = "DP-2", mode = "preferred", position = "auto", scale = 2 })
    ]])
    plug(display("DP-7", "Dell Inc. DELL U2723QE 2222", { 597, 336 }, { "3840x2160@60" }))
    now("now")' 'now DP-5: 2560x1440@74.78 at 0x0, 1.25
now DP-2: preferred at auto, 2
now DP-7: preferred at auto, 1.5'
}

@test "a catch-all of yours is yours: only preferred and auto are worked out" {
  catch_all() { echo "hl.monitor({ output = \"\", mode = \"$1\", position = \"auto\", scale = $2, transform = ${3:-0} })"; }
  gives "monitors = { l27h() } load_config([[$(catch_all highrr 1)]]) now('set')" 'set DP-5: highrr at auto, 1'
  gives "monitors = { dell() } load_config([[$(catch_all highrr '"auto"')]]) now('scale')" 'scale DP-2: highrr at auto, 1.5'
  gives "monitors = { l27h() } load_config([[$(catch_all preferred 1.25)]]) now('mode')" 'mode DP-5: 2560x1440@99.95 at auto, 1.25'
  gives "monitors = { l27h() } load_config([[$(catch_all 1920x1080@60 '"auto"' 1)]]) now('turned')" 'turned DP-5: 1920x1080@60 at auto, 1, turned 1'
}

@test "two displays of one description are told apart by their connectors" {
  gives 'local twin = function(name) return display(name, "Dell Inc. DELL P2422H", { 527, 296 }, { "1920x1080@60", "1920x1080@75" }) end
    monitors = { twin("DP-1"), twin("DP-2"), display("DP-3", "Dell Inc. DELL P2422H 7XYZ123", { 527, 296 }, { "1920x1080@60" }) }
    load_config()
    now("loaded")
    for _, d in ipairs(monitors) do print(nova.displays.key(d, monitors)) end
    nova.displays.switch("DP-1", false)
    now("off")' 'loaded DP-1: 1920x1080@75 at auto, 1
loaded DP-2: 1920x1080@75 at auto, 1
loaded DP-3: preferred at auto, 1
DP-1
DP-2
desc:Dell Inc. DELL P2422H 7XYZ123
off DP-1: off
off DP-2: 1920x1080@75 at auto, 1
off DP-3: preferred at auto, 1'
}

@test "Hyprland's stand-in for no display is left alone" {
  gives 'monitors = { display("FALLBACK", "", { 0, 0 }, { "1920x1080@60" }, { available_modes = {} }) }
    load_config()
    print(sent)' 1
}

# What each display gets, from its size and resolution: the nearest of
# Settings' scales to its density over 110 to the inch (136 under 18"), and
# 1080 lines or more where it says no size of a desk's display: none, or a
# TV's, 60 cm tall or more.
@test "the scale for a display's size: a Mac's sizes, never a 2x guess for one with no size" {
  run hypr '
    require("default.hypr.lib")
    local displays = require("default.hypr.displays")
    for _, case in ipairs({
      { "27in 1440p", 597, 336, 2560, 1440 },
      { "27in 4K", 597, 336, 3840, 2160 },
      { "32in 4K", 708, 398, 3840, 2160 },
      { "24in 4K", 527, 296, 3840, 2160 },
      { "24in 1080p", 527, 296, 1920, 1080 },
      { "34in ultrawide", 797, 334, 3440, 1440 },
      { "27in 5K", 597, 336, 5120, 2880 },
      { "15.6in 4K portable", 344, 194, 3840, 2160 },
      { "15.6in 1080p portable", 344, 194, 1920, 1080 },
      { "65in 4K TV", 1430, 800, 3840, 2160 },
      { "55in 4K TV", 1210, 680, 3840, 2160 },
      { "57in 7680x2160 desk display", 1395, 392, 7680, 2160 },
      { "49in 5120x1440 ultrawide", 1196, 336, 5120, 1440 },
      { "48in 4K OLED at a desk", 1062, 597, 3840, 2160 },
      { "no size, 1080p projector", 0, 0, 1920, 1080 },
      { "no size, 4K", 0, 0, 3840, 2160 },
      { "its shape alone, 16x9 mm", 16, 9, 1920, 1080 },
      { "a size of another shape", 160, 160, 3840, 2160 },
    }) do
      local d = { name = "DP-1", physical_width = case[2], physical_height = case[3] }
      print(case[1] .. " " .. displays.scale_for(d, case[4], case[5]))
    end'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = "27in 1440p 1
27in 4K 1.5
32in 4K 1.25
24in 4K 1.6
24in 1080p 1
34in ultrawide 1
27in 5K 2
15.6in 4K portable 2
15.6in 1080p portable 1
65in 4K TV 2
55in 4K TV 2
57in 7680x2160 desk display 1.25
49in 5120x1440 ultrawide 1
48in 4K OLED at a desk 1
no size, 1080p projector 1
no size, 4K 2
its shape alone, 16x9 mm 1
a size of another shape 2" ]
}

@test "the best refresh is at the preferred resolution only, and a rate within half a hertz is the same" {
  run hypr '
    require("default.hypr.lib")
    local displays = require("default.hypr.displays")
    local function modes(list)
      local d = { available_modes = {} }
      for i, m in ipairs(list) do
        local w, h, r = m:match("^(%d+)x(%d+)@([%d.]+)$")
        d.available_modes[i] = { width = tonumber(w), height = tonumber(h), refresh_rate = tonumber(r), preferred = i == 1 }
      end
      return tostring(displays.best_mode(d))
    end
    -- A TV: 4K at 60 preferred, 120 only at 1080p, and a 4096x2160 it scales down.
    print(modes({ "3840x2160@60", "4096x2160@60", "1920x1080@120", "1920x1080@60" }))
    print(modes({ "1920x1080@60", "1920x1080@59.94", "1920x1080@50" }))
    print(modes({ "2560x1440@59.951", "2560x1440@143.973", "2560x1440@120", "2560x1440@165.08" }))
    print(modes({}))'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = "nil
nil
2560x1440@165.08
nil" ]
}

# ------------------------------------------------- remembered for next time

@test "a display lights at its best at once the next time, at its rule's mode when it has one since" {
  hypr 'monitors = { panel(), l27h() } load_config()'
  # The next session: none is on yet as the config loads.
  next='load_config(mine)
    monitors = { panel(), l27h() }
    now("next")'
  gives "$next" 'next eDP-1: preferred at auto, 2
next DP-5: 2560x1440@99.95 at auto, 1'
  # Another catch-all: worked out again from it.
  gives "mine = [[hl.monitor({ output = '', mode = 'highrr', position = 'auto', scale = 1 })]] $next" 'next eDP-1: highrr at auto, 1
next DP-5: highrr at auto, 1'
  rule "$lenovo" 2560x1440@74.78 auto 1.25 | settings
  gives "$next" 'next eDP-1: preferred at auto, 2
next DP-5: 2560x1440@74.78 at auto, 1.25'
}

@test "what is remembered is written only when it changes, is only data, and holds no display known by its port alone" {
  local modes=$HOME/.local/state/nova/display-modes.lua
  hypr 'monitors = { panel(), l27h() } load_config()'
  touch -d 2000-01-01 "$modes"
  hypr 'monitors = { panel(), l27h() } load_config()'
  [ "$(stat -c %Y "$modes")" -eq "$(date -d 2000-01-01 +%s)" ]
  for content in "os.execute('touch $SCRATCH/ran') return {}" 'return 5' 'return { 5, { output = 5 } }' 'not Lua'; do
    printf '%s' "$content" >"$modes"
    gives 'monitors = { l27h() } load_config() now("now")' 'now DP-5: 2560x1440@99.95 at auto, 1'
  done
  [ ! -e "$SCRATCH/ran" ]
  rm "$modes"
  hypr 'local twin = function(name) return display(name, "Dell Inc. DELL P2422H", { 527, 296 }, { "1920x1080@60", "1920x1080@75" }) end
    monitors = { twin("DP-1"), twin("DP-2") }
    load_config()'
  [ ! -e "$modes" ]
}

# ------------------------------------------------------- where the displays go

@test "displays kept where they cover each other: the panel stays and the other goes beside it, in whatever order they come" {
  { rule eDP-1 3840x2400@60 0x0 2; rule "$lenovo" 2560x1440@99.95 0x0 1; } | settings
  for order in 'panel(), l27h()' 'l27h(), panel()'; do
    gives "monitors = { $order }
      load_config()
      print(rule_for(find('eDP-1')).position, rule_for(find('DP-5')).position, #covered)" $'0x0\tauto\t0'
  done
  # Alone, each has its own place; and the one that is not here comes beside it.
  gives 'monitors = { l27h() }
    load_config()
    now("alone")
    plug(panel())
    now("both")' 'alone DP-5: 2560x1440@99.95 at 0x0, 1
both DP-5: 2560x1440@99.95 at auto, 1
both eDP-1: 3840x2400@60 at 0x0, 2'
  # Two that are no panel: the same one stays each time.
  { rule "$lenovo" 2560x1440@99.95 0x0 1; rule "$dell" 3840x2160@60 0x0 2; } | settings
  gives 'monitors = { l27h(), dell() }
    load_config()
    now("loaded")
    unplug("DP-2")
    plug(dell())
    now("again")' 'loaded DP-5: 2560x1440@99.95 at auto, 1
loaded DP-2: 3840x2160@60 at 0x0, 2
again DP-5: 2560x1440@99.95 at auto, 1
again DP-2: 3840x2160@60 at 0x0, 2'
}

@test "the arrangement kept for the very displays on is where they go, plugged in, taken away and plugged in again" {
  { rule eDP-1 3840x2400@60 0x0 2
    rule "$lenovo" 2560x1440@99.95 0x0 1
    arrangement eDP-1 2560x240 "$lenovo" 0x0
    arrangement eDP-1 0x0 "$dell" 1920x0
    arrangement eDP-1 5x5 "$lenovo" here "$dell" 7x7; } | settings
  gives 'monitors = { panel() }
    load_config()
    plug(l27h())
    now("desk")
    unplug("DP-5")
    now("away")
    plug(dell())
    now("office")
    unplug("DP-2")
    plug(l27h())
    now("desk again")
    plug(dell())
    now("all three")' 'desk eDP-1: 3840x2400@60 at 2560x240, 2
desk DP-5: 2560x1440@99.95 at 0x0, 1
away eDP-1: 3840x2400@60 at 0x0, 2
office eDP-1: 3840x2400@60 at 0x0, 2
office DP-2: preferred at 1920x0, 1.5
desk again eDP-1: 3840x2400@60 at 2560x240, 2
desk again DP-5: 2560x1440@99.95 at 0x0, 1
all three eDP-1: 3840x2400@60 at 0x0, 2
all three DP-5: 2560x1440@99.95 at auto, 1
all three DP-2: preferred at auto, 1.5'
}

@test "a display taken away is gone at once: the others go where they are kept without it, and its place is free" {
  { rule eDP-1 3840x2400@60 0x0 2
    rule "$lenovo" 2560x1440@99.95 1920x0 1
    rule "$dell" 3840x2160@60 4480x0 1.5
    arrangement eDP-1 0x0 "$lenovo" 1920x0 "$dell" 4480x0
    arrangement eDP-1 2560x240 "$dell" 0x0; } | settings
  gives 'monitors = { panel(), l27h(), dell() }
    load_config()
    unplug("DP-5")
    now("two")
    print("gone " .. rules[LENOVO].position)' 'two eDP-1: 3840x2400@60 at 2560x240, 2
two DP-2: 3840x2160@60 at 0x0, 1.5
gone auto'
  rm "$SETTINGS"
  # One of two of a description: the other goes by it again.
  gives 'local twin = function(name) return display(name, "Dell Inc. DELL P2422H", { 527, 296 }, { "1920x1080@60", "1920x1080@75" }) end
    monitors = { twin("DP-1"), twin("DP-2") }
    load_config()
    unplug("DP-1")
    print(rules["desc:Dell Inc. DELL P2422H"].mode)' '1920x1080@75'
}

@test "an arrangement made in Settings holds at once, over the one before: for a plug, and for the lid" {
  { rule eDP-1 3840x2400@60 0x0 2
    rule "$lenovo" 2560x1440@99.95 1920x0 1
    arrangement eDP-1 0x0 "$lenovo" 1920x0; } | settings
  gives 'monitors = { panel(), l27h() }
    load_config()
    -- As nova monitor gives it (tests/unit/cli/monitor.bats).
    hl.monitor({ output = "eDP-1", mode = "3840x2400@60", position = "2560x0", scale = 2 })
    hl.monitor({ output = LENOVO, mode = "2560x1440@99.95", position = "0x0", scale = 1 })
    nova.displays.arrangement_kept({ ["eDP-1"] = "2560x0", [LENOVO] = "0x0" })
    now("moved")
    unplug("DP-5")
    plug(l27h())
    now("plugged")
    hl.monitor({ output = "eDP-1", disabled = true })
    off(find("eDP-1"))
    hl.monitor({ output = "eDP-1", disabled = false })
    on(find("eDP-1"))
    now("lid")' 'moved eDP-1: 3840x2400@60 at 2560x0, 2
moved DP-5: 2560x1440@99.95 at 0x0, 1
plugged eDP-1: 3840x2400@60 at 2560x0, 2
plugged DP-5: 2560x1440@99.95 at 0x0, 1
lid eDP-1: 3840x2400@60 at 2560x0, 2
lid DP-5: 2560x1440@99.95 at 0x0, 1'
}

@test "a setting of a display that Settings did not arrange leaves it where it was" {
  rule "$lenovo" 2560x1440@74.78 "" 1.25 | settings
  # Both where Hyprland puts them, in the order they come.
  gives 'monitors = { panel(), l27h() }
    load_config()
    now("auto")' 'auto eDP-1: preferred at auto, 2
auto DP-5: 2560x1440@74.78 at auto, 1.25'
  # Where your monitors.lua has it, by either name, or as its catch-all says.
  for mine in 'output = "DP-5"' 'output = LENOVO'; do
    gives "monitors = { panel(), l27h() }
      load_config([[
        hl.monitor({ output = 'eDP-1', mode = 'preferred', position = '0x0', scale = 2 })
        hl.monitor({ $mine, mode = 'preferred', position = '-2048x0', scale = 1 })
      ]])
      now('yours')" 'yours eDP-1: preferred at 0x0, 2
yours DP-5: 2560x1440@74.78 at -2048x0, 1.25'
  done
  gives 'monitors = { l27h() }
    load_config([[hl.monitor({ output = "", mode = "preferred", position = "auto-left", scale = 1 })]])
    now("left")' 'left DP-5: 2560x1440@74.78 at auto-left, 1.25'
}

@test "a display's variable refresh changed alone is one Hyprland sees, and your colours stay" {
  # Hyprland applies a rule again where anything of it but its vrr differs
  # (MonitorRule.cpp, compare), and takes a saturation of 0 or less for none.
  gives 'monitors = { panel(), l27h() }
    load_config()
    local function change(vrr)
      local before = {}
      for k, v in pairs(rules[LENOVO] or {}) do before[k] = v end
      hl.monitor({ output = LENOVO, mode = "2560x1440@99.95", scale = 1, vrr = vrr })
      nova.displays.changed()
      local seen = false
      for k, v in pairs(rules[LENOVO]) do seen = seen or k ~= "vrr" and before[k] ~= v end
      print(rules[LENOVO].vrr, seen, (rules[LENOVO].sdrsaturation or 1) <= 0)
    end
    change(3) change(1) change(0) change(0) change(3)
    hl.monitor({ output = DELL, sdrsaturation = 1.2 })
    hl.monitor({ output = DELL, vrr = 1 })
    print(rules[DELL].sdrsaturation)' $'3\ttrue\ttrue
1\ttrue\ttrue
0\ttrue\ttrue
0\tfalse\ttrue
3\ttrue\ttrue
1.2'
}

@test "an arrangement kept at one size and shown at another stays edge to edge" {
  # The panel at 1.6 since, 2400 wide where it was 1920.
  { rule eDP-1 3840x2400@60 0x0 1.6; rule "$lenovo" 2560x1440@99.95 1920x0 1; arrangement eDP-1 0x0 "$lenovo" 1920x0; } | settings
  both='monitors = { panel(), l27h() } load_config() now("now")'
  gives "$both" 'now eDP-1: 3840x2400@60 at 0x0, 1.6
now DP-5: 2560x1440@99.95 at 2400x0, 1'
  # One made smaller leaves no gap.
  { rule eDP-1 3840x2400@60 2560x0 2; rule "$lenovo" 2560x1440@99.95 0x0 1.25; arrangement eDP-1 2560x0 "$lenovo" 0x0; } | settings
  gives "$both" 'now eDP-1: 3840x2400@60 at 2048x0, 2
now DP-5: 2560x1440@99.95 at 0x0, 1.25'
  # Above the panel, and turned since.
  { rule eDP-1 3840x2400@60 0x1440 2; rule "$lenovo" 2560x1440@99.95 0x0 1 1; arrangement eDP-1 0x1440 "$lenovo" 0x0; } | settings
  gives "$both" 'now eDP-1: 3840x2400@60 at 0x2560, 2
now DP-5: 2560x1440@99.95 at 0x0, 1, turned 1'
  # 2560 / 1.67 is no whole number: Hyprland takes 200/120, and 1536 pixels.
  { rule eDP-1 3840x2400@60 1536x0 2; rule "$lenovo" 2560x1440@99.95 0x0 1.67; arrangement eDP-1 1536x0 "$lenovo" 0x0; } | settings
  gives "$both" 'now eDP-1: 3840x2400@60 at 1536x0, 2
now DP-5: 2560x1440@99.95 at 0x0, 1.67'
}

@test "a display over or under another and not in line with it stays there as one of them is made larger or smaller" {
  both='monitors = { panel(), l27h() } load_config() now("now")'
  # The panel under the middle of the L27h-4A, which was at 1.25 and is at 1.
  { rule "$lenovo" 2560x1440@99.95 0x0 1; rule eDP-1 3840x2400@60 64x1152 2; arrangement "$lenovo" 0x0 eDP-1 64x1152; } | settings
  gives "$both" 'now eDP-1: 3840x2400@60 at 64x1440, 2
now DP-5: 2560x1440@99.95 at 0x0, 1'
  # The L27h-4A over it, further to the right.
  { rule "$lenovo" 2560x1440@99.95 500x0 1; rule eDP-1 3840x2400@60 0x1152 2; arrangement "$lenovo" 500x0 eDP-1 0x1152; } | settings
  gives "$both" 'now eDP-1: 3840x2400@60 at 0x1440, 2
now DP-5: 2560x1440@99.95 at 500x0, 1'
  # And made smaller, with no gap between them.
  { rule "$lenovo" 2560x1440@99.95 500x0 1.25; rule eDP-1 3840x2400@60 0x1440 2; arrangement "$lenovo" 500x0 eDP-1 0x1440; } | settings
  gives "$both" 'now eDP-1: 3840x2400@60 at 0x1440, 2
now DP-5: 2560x1440@99.95 at 500x288, 1.25'
}

@test "three displays, one beside a display and under another: it stays under the one it was put under" {
  # The Dell's left edge is in line with the panel's; it is beside the L27h-4A
  # too, which reaches down to 1440.
  for panel in 1.6:1500 2.5:960; do
    { rule "$lenovo" 2560x1440@99.95 0x0 1
      rule eDP-1 3840x2400@60 2560x0 "${panel%:*}"
      rule "$dell" 3840x2160@60 2560x1200 2
      arrangement "$lenovo" 0x0 eDP-1 2560x0 "$dell" 2560x1200; } | settings
    gives 'monitors = { panel(), l27h(), dell() }
      load_config()
      print(rule_for(find("DP-2")).position, rule_for(find("eDP-1")).position, #covered)' "2560x${panel#*:}"$'\t2560x0\t0'
  done
}

@test "no display is left where the pointer cannot get to, when the one between goes or another comes" {
  # The middle one of three: the two others close up, in their order.
  { rule eDP-1 3840x2400@60 5120x0 2
    rule "$lenovo" 2560x1440@99.95 0x0 1
    rule "$dell" 3840x2160@60 2560x0 1.5
    arrangement "$lenovo" 0x0 "$dell" 2560x0 eDP-1 5120x0; } | settings
  gives 'monitors = { panel(), l27h(), dell() }
    load_config()
    unplug("DP-2")
    now("closed up")' 'closed up eDP-1: 3840x2400@60 at 2560x0, 2
closed up DP-5: 2560x1440@99.95 at 0x0, 1'
  # The one above the panel: the other met the panel only at a corner.
  { rule eDP-1 3840x2400@60 0x1440 2
    rule "$lenovo" 2560x1440@99.95 0x0 1
    rule "$dell" 3840x2160@60 2560x0 1.5
    arrangement "$lenovo" 0x0 "$dell" 2560x0 eDP-1 0x1440; } | settings
  gives 'monitors = { panel(), l27h(), dell() }
    load_config()
    now("three")
    unplug("DP-5")
    now("two")' 'three eDP-1: 3840x2400@60 at 0x1440, 2
three DP-5: 2560x1440@99.95 at 0x0, 1
three DP-2: 3840x2160@60 at 2560x0, 1.5
two eDP-1: 3840x2400@60 at 0x1440, 2
two DP-2: 3840x2160@60 at 1920x1440, 1.5'
  # A panel kept under the display at home, and a display it never saw.
  { rule eDP-1 3840x2400@60 0x1440 2; rule "$lenovo" 2560x1440@99.95 0x0 1; arrangement "$lenovo" 0x0 eDP-1 0x1440; } | settings
  gives 'monitors = { panel() }
    load_config()
    plug(dell())
    now("new")' 'new eDP-1: 3840x2400@60 at 0x1440, 2
new DP-2: preferred at 1920x1440, 1.5'
  # Another in place of the one between, which Hyprland puts at the far right.
  { rule eDP-1 3840x2400@60 0x0 2
    rule "$lenovo" 2560x1440@99.95 -2560x1200 1
    arrangement eDP-1 0x0 "$dell" -2560x0 "$lenovo" -2560x1200; } | settings
  gives 'monitors = { panel(), l27h(), display("DP-9", "Other 27 1", { 597, 336 }, { "2560x1440@60" }) }
    load_config()
    now("swapped")' 'swapped eDP-1: 3840x2400@60 at 0x0, 2
swapped DP-5: 2560x1440@99.95 at 4480x0, 1
swapped DP-9: preferred at 1920x0, 1'
  rm "$SETTINGS"
  # A gap of yours is yours.
  gives 'monitors = { panel(), l27h() }
    load_config([[
      hl.monitor({ output = "eDP-1", mode = "preferred", position = "0x0", scale = 2 })
      hl.monitor({ output = "DP-5", mode = "preferred", position = "3000x0", scale = 1 })
    ]])
    now("yours")' 'yours eDP-1: preferred at 0x0, 2
yours DP-5: preferred at 3000x0, 1
out of reach: DP-5'
}

@test "a display whose place is another's by now comes beside it, never over it" {
  # Off in the bar, the panel made larger, and on again.
  { rule eDP-1 3840x2400@60 0x0 2; rule "$lenovo" 2560x1440@99.95 1920x0 1; arrangement eDP-1 0x0 "$lenovo" 1920x0; } | settings
  gives 'monitors = { panel(), l27h() }
    load_config()
    nova.displays.switch("DP-5", false)
    off(find("DP-5"))
    focused = find("eDP-1")
    focused.scale = 2
    nova.displays.rescale(1.6)
    nova.displays.switch("DP-5", true)
    on(find("DP-5"))
    now("on")' 'exec nova-monitor remember '\''eDP-1'\'' scale 1.6; nova-hyprland-x11-scale
on eDP-1: 3840x2400@60 at 0x0, 1.6
on DP-5: 2560x1440@99.95 at 2400x0, 1'
  rm "$SETTINGS"
  # A rule of yours that puts the L27h-4A over the panel, plugged in again and again.
  gives 'monitors = { panel() }
    load_config([[
      hl.monitor({ output = "", mode = "preferred", position = "auto", scale = "auto" })
      hl.monitor({ output = "eDP-1", mode = "preferred", position = "0x0", scale = 2 })
      hl.monitor({ output = "]] .. LENOVO .. [[", mode = "preferred", position = "-1000x0", scale = 1 })
    ]])
    plug(l27h())
    unplug("DP-5")
    plug(l27h())
    now("now")' 'now eDP-1: preferred at 0x0, 2
now DP-5: preferred at auto, 1'
}

# -------------------------------------------------------------- the switches

@test "off and on in the bar, a display comes back as it was, and another on its port later is not off" {
  gives 'monitors = { panel(), l27h() }
    load_config()
    nova.displays.switch("DP-5", false)
    off(find("DP-5"))
    now("off")
    nova.displays.switch("DP-5", true)
    on(find("DP-5"))
    now("on")
    nova.displays.switch("DP-5", false)
    unplug("DP-5")
    plug(dell("DP-5"))
    now("another")' 'off eDP-1: preferred at auto, 2
off DP-5: off
on eDP-1: preferred at auto, 2
on DP-5: 2560x1440@99.95 at auto, 1
another eDP-1: preferred at auto, 2
another DP-5: preferred at auto, 1.5'
  rule "$lenovo" 2560x1440@74.78 0x0 1.25 | settings
  gives 'monitors = { l27h() }
    load_config()
    nova.displays.switch("DP-5", false)
    nova.displays.switch("DP-5", false)
    nova.displays.switch("DP-5", true)
    now("on")' 'on DP-5: 2560x1440@74.78 at 0x0, 1.25'
}

@test "the scale keys: the focused display alone, to the next scale Settings offers, kept as the exact step" {
  gives 'monitors = { panel(), l27h() }
    load_config()
    focused = find("DP-5")
    for _, step in ipairs({ { 1, "up" }, { 1.25, "up" }, { 1.6, "up" }, { 2, "up" }, { 2, "down" }, { 1, "down" }, { 1, 1.3 } }) do
      focused.scale = step[1]
      print(step[1], step[2])
      nova.displays.rescale(step[2])
    end
    now("now")
    focused = nil
    nova.displays.rescale("up")' "$(sed 's/^scale /exec nova-monitor remember '\''DP-5'\'' scale /; s/^exec.*/&; nova-hyprland-x11-scale/' <<'EOF'
1	up
scale 1.25
1.25	up
scale 1.6
1.6	up
scale 2
2	up
2	down
scale 1.6
1	down
1	1.3
scale 1.3333333333333333
now eDP-1: preferred at auto, 2
now DP-5: 2560x1440@99.95 at auto, 1.33333
EOF
)"
}

@test "the scale keys, the bar's display panel and Settings offer the same scales" {
  keys=$(sed -n 's/^local presets = { \(.*\) }$/\1/p' "$REPO_ROOT/data/hypr/displays.lua")
  bar=$(sed -n 's/.*readonly property var presets: \[\(.*\)\]$/\1/p' "$REPO_ROOT/src/shell/plugins/panels/monitor/Panel.qml" | tr -d '"')
  [ -n "$keys" ]
  [ "$keys" = "$bar" ]
  grep -qF "then [$keys]" "$REPO_ROOT/src/cli/bin/nova-monitor"
}

@test "Settings is told when the displays change, once, and Hyprland nothing when they do not" {
  { rule eDP-1 3840x2400@60 0x0 2; rule "$lenovo" 2560x1440@99.95 0x0 1; arrangement eDP-1 2560x240 "$lenovo" 0x0; } | settings
  gives 'monitors = { panel(), l27h() }
    load_config()
    local function told(what) print(what, sent, table.concat(events, ",")) sent, events = 0, {} end
    sent, events = 0, {}
    nova.displays.settle()
    told("again")
    -- A scale alone, from Settings: nothing else moves.
    hl.monitor({ output = LENOVO, scale = 1 })
    nova.displays.changed()
    told("same")
    hl.monitor({ output = "eDP-1", position = "0x0", scale = 1.6 })
    sent = 0
    nova.displays.changed()
    print(#events)
    now("scaled")' $'again\t0\t
same\t1\tnova-displays
1
scaled eDP-1: 3840x2400@60 at 2560x240, 1.6
scaled DP-5: 2560x1440@99.95 at 0x0, 1'
}

@test "the main display: the pointer starts on it at login, and without it the first workspace is on another" {
  echo "nova.displays.main(\"$lenovo\")" | settings
  local login='local pointer
    hl.config = function(t) pointer = t.cursor and t.cursor.default_monitor or pointer end
    hl.workspace_rule = function(t) print(t.workspace .. " on " .. t.monitor) end
    -- The displays come after the config.
    load_config()
    print("starts on " .. pointer)'
  gives "$login plug(panel()) plug(l27h()) fire('hyprland.start') print('then on ' .. pointer .. '.')" "1 on $lenovo
starts on $lenovo
then on ."
  gives "$login plug(panel()) fire('hyprland.start')" "1 on $lenovo
starts on $lenovo
go to workspace 1"
  # Loaded again in the session, the pointer stays where it is.
  gives "monitors = { panel(), l27h() }
    hl.config = function(t) print('pointer') end
    load_config()" ''
}

# ------------------------------------------------------------- workspaces
# Hyprland brings the workspaces of a display back itself on the connector it
# left; Nova on any connector.

@test "a display back on another port gets its workspaces back, the one it showed in view" {
  gives 'monitors = { panel(), l27h() }
    ws(1, "eDP-1", true); ws(2, "DP-5"); ws(3, "DP-5", true)
    load_config()
    unplug("DP-5")
    local back = l27h()
    back.name = "DP-6"
    plug(back)' 'move 2 to DP-6
move 3 to DP-6
show 3 on DP-6'
}

@test "a display that showed another's picture for a while gets its workspaces back, the one it showed in view" {
  local mirror='hl.monitor({ output = LENOVO, mode = "2560x1440@99.95", scale = 1, mirror = "eDP-1" })
    mirroring(monitors[2], true)'
  local scene='monitors = { panel(), l27h() }
    ws(1, "eDP-1", true); ws(2, "DP-5"); ws(3, "DP-5", true)
    load_config() '
  local back='move 2 to DP-5
move 3 to DP-5
show 3 on DP-5'
  # In Settings, and by the key, which loads the config again each time.
  gives "$scene $mirror
    hl.monitor({ output = LENOVO, mirror = '' })
    mirroring(monitors[2], false)" "$back"
  gives "$scene $mirror" ''
  gives 'monitors = { panel(), l27h() }
    monitors[2].is_mirror = true
    ws(1, "eDP-1", true); ws(2, "eDP-1"); ws(3, "eDP-1")
    load_config()
    mirroring(monitors[2], false)' "$back"
  # Plugged in again while it shows another's, none go to it.
  gives "$scene $mirror
    fire('monitor.added', monitors[2])" ''
}

@test "back on its own port, where Hyprland has brought them back, nothing is left to move" {
  gives 'monitors = { panel(), l27h() }
    ws(1, "eDP-1", true); ws(2, "DP-5", true)
    load_config()
    unplug("DP-5")
    -- Hyprland moves them before it tells of the display.
    local back = l27h()
    monitors[#monitors + 1] = back
    move(2, "DP-5")
    back.active_workspace = workspaces[2]
    fire("monitor.added", back)
    print("again, on another port")
    unplug("DP-5")
    local other = l27h()
    other.name = "DP-6"
    plug(other)' 'again, on another port
move 2 to DP-6
show 2 on DP-6'
}

@test "another display on the port it left: Hyprland gives it the workspaces, and they still go home" {
  gives 'monitors = { panel(), l27h() }
    ws(1, "eDP-1", true); ws(2, "DP-5", true)
    load_config()
    unplug("DP-5")
    local other = dell("DP-5")
    monitors[#monitors + 1] = other
    move(2, "DP-5")
    fire("monitor.added", other)
    print("home, on another port")
    local back = l27h()
    back.name = "DP-6"
    plug(back)' 'home, on another port
move 2 to DP-6
show 2 on DP-6'
}

@test "a workspace moved by hand in between stays there, and one gone is forgotten" {
  gives 'monitors = { panel(), l27h(), dell() }
    ws(1, "eDP-1", true); ws(2, "DP-5"); ws(3, "DP-5"); ws(4, "DP-5", true); ws(5, "DP-2", true)
    load_config()
    unplug("DP-5")
    move(2, "DP-2")
    forget(4)
    local back = l27h()
    back.name = "DP-6"
    plug(back)' 'move 3 to DP-6'
}

@test "a dock's two displays going at once: each gets its own workspaces back" {
  gives 'monitors = { l27h(), dell("DP-7"), panel() }
    ws(1, "eDP-1", true); ws(2, "DP-5", true); ws(3, "DP-7", true)
    load_config()
    unplug("DP-5")
    unplug("DP-7")
    local back = l27h()
    back.name = "DP-8"
    plug(back)
    plug(dell("DP-9"))' 'move 2 to DP-8
show 2 on DP-8
move 3 to DP-9
show 3 on DP-9'
}

@test "the display in use goes: the keys go to the window last used on the one left, else its own comes in sight" {
  local two='monitors = { panel(), l27h() }
    local home, away = ws(1, "eDP-1", true), ws(2, "DP-5", true)
    window = { title = "browser", workspace = away }
    focused = find("eDP-1")
    load_config()'
  gives "$two
    home.last_window = { title = \"editor\", workspace = home }
    unplug(\"DP-5\")" 'keys to the editor'
  gives "$two
    unplug(\"DP-5\")" 'keys to the browser'
  # The other one goes, and the window in use is in sight.
  gives "$two
    home.last_window, window = { title = \"editor\" }, { title = \"mail\", workspace = { active = true } }
    unplug(\"DP-5\")" ''
}

@test "what had to leave a display is remembered over a reload, by this Hyprland alone, and is only data" {
  hypr 'monitors = { panel(), l27h() }
    ws(1, "eDP-1", true); ws(2, "DP-5", true)
    load_config()
    unplug("DP-5")'
  again='monitors = { panel() }
    ws(1, "eDP-1", true); ws(2, "eDP-1")
    load_config()
    local back = l27h()
    back.name = "DP-6"
    plug(back)'
  INSTANCE=another gives "$again" ''
  gives "$again" 'move 2 to DP-6
show 2 on DP-6'
  # Taken back, it is forgotten.
  gives "$again" ''
  write_file "$SCRATCH/run/nova/display-workspaces.lua" "os.execute('touch $SCRATCH/ran') return { instance = 'one', homes = { ['2'] = '$lenovo' } }"
  gives "$again" ''
  [ ! -e "$SCRATCH/ran" ]
}
