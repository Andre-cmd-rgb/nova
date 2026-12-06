#!/usr/bin/env bats

# Displays plugged in and taken away (data/hypr/displays.lua), against a
# stand-in for Hyprland's Lua API: hl.get_monitors() answers from `monitors`
# and hl.get_workspaces() from `workspaces`; plug() and unplug() do what
# Hyprland does and run the handlers the config gave hl.on() as it would;
# every rule Hyprland is given, workspace moved and workspace shown is
# printed, in order. With `refuse` set, a rule fails. It keeps the rules as
# Hyprland does, and lays the displays out by them (lay_out), noting any
# two that cover each other in `covered`.

load ../test_helper

setup() {
  setup_scratch
  mkdir -p "$SCRATCH/nova/default" "$SCRATCH/home/.config/hypr"
  ln -s "$REPO_ROOT/data/hypr" "$SCRATCH/nova/default/hypr"
  TOGGLES=$SCRATCH/home/.local/state/nova/toggles/hypr
  # Nova's catch-all, as ~/.config/hypr/monitors.lua has it.
  catch_all='hl.monitor({ output = "", mode = "preferred", position = "auto", scale = "auto" })'
}

teardown() { teardown_scratch; }

# Runs a Lua chunk after the stand-in hl and Nova's bootstrap.
hypr() { # lua
  HOME=$SCRATCH/home NOVA_PATH=$SCRATCH/nova XDG_RUNTIME_DIR=$SCRATCH/run \
    HYPRLAND_INSTANCE_SIGNATURE=${INSTANCE:-one} lua -e '
    local function show(v)
      if type(v) ~= "table" then return tostring(v) end
      local keys = {}
      for k in pairs(v) do keys[#keys + 1] = k end
      table.sort(keys)
      local parts = {}
      for _, k in ipairs(keys) do parts[#parts + 1] = k .. "=" .. show(v[k]) end
      return "{" .. table.concat(parts, ",") .. "}"
    end
    monitors, workspaces, handlers, rules, order, events = {}, {}, {}, {}, {}, {}
    -- The rule Hyprland has for <output>, as one line.
    function rule(output) return show(rules[output]) end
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
          if not w and r.mode == "preferred" then w, h = d.available_modes[1].width, d.available_modes[1].height end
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
      -- Refused, with refuse set: the call fails. Kept as Hyprland keeps
      -- it in rules[output]: the rule made before for that output, with the
      -- keys this one names changed.
      monitor = function(spec)
        if refuse then error("refused") end
        print("monitor " .. show(spec))
        -- One with no output Hyprland refuses, and makes nothing of.
        if type(spec) ~= "table" or (type(spec.output) ~= "string" and type(spec.output) ~= "number") then return end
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
      get_workspaces = function() return workspaces end,
      dsp = { workspace = { move = function(t) return { move = t } end }, event = function(e) return { event = e } end },
      dispatch = function(d)
        -- An event on the socket of Hyprland (custom>>...), kept in <events>.
        if d.event then
          events[#events + 1] = d.event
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
    -- display on, then it is gone.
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
      for i, o in ipairs(monitors) do
        if o == d then table.remove(monitors, i) end
      end
      fire("monitor.removed", d)
      lay_out("unplugged " .. name)
    end
    -- The config as ~/.config/hypr/hyprland.lua loads it, with <mine> for
    -- monitors.lua.
    function load_config(mine)
      require("default.hypr.lib")
      require("default.hypr.displays")
      load(mine)()
      require("default.hypr.toggles")
    end
    -- Displays of the kinds the tests plug in.
    l27h = function() return display("DP-5", "Lenovo Group Limited L27h-4A UPHTD4K5", { 597, 336 },
      { "2560x1440@59.951", "2560x1440@99.946", "2560x1440@74.78", "1920x1080@99.93", "1920x1080@60" }) end
    panel = function() return display("eDP-1", "LG Display 0x06AA", { 344, 215 }, { "3840x2400@60" }) end
    dofile(os.getenv("NOVA_PATH") .. "/default/hypr/bootstrap.lua")
  ' -e "$1" </dev/null
}

@test "a display with no rule of its own comes up at its own resolution's best refresh, at the scale for its size" {
  run hypr "monitors = { panel(), l27h() }
    load_config('$catch_all')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  # The catch-all as monitors.lua makes it, then the laptop panel's own and
  # the L27h-4A's. The panel has one mode; with no hardware profile naming
  # it, it is scaled for its size as a laptop's panel, 136 to the inch: a 16"
  # 3840x2400 one at 2. The L27h-4A: 2560x1440 at 99.95 Hz, not its preferred
  # mode's 59.95, and at 1, a 27" 1440p display's 109 to the inch.
  [ "${lines[0]}" = "monitor {mode=preferred,output=,position=auto,scale=auto}" ]
  [ "${lines[1]}" = "monitor {mode=preferred,output=eDP-1,position=auto,scale=2}" ]
  [ "${lines[2]}" = "monitor {mode=2560x1440@99.95,output=desc:Lenovo Group Limited L27h-4A UPHTD4K5,position=auto,scale=1}" ]
  [ "${#lines[@]}" -eq 3 ]
}

@test "the laptop's panel is scaled for its size only where nothing names it: a hardware profile's scale stays" {
  run hypr "monitors = { display('eDP-1', 'AU Optronics 0x1234', { 302, 189 }, { '2880x1800@120', '2880x1800@60' }) }
    load_config('$catch_all')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  # A 14" 2880x1800 panel, 243 to the inch: 1.6, nearer than 2.
  [ "${lines[1]}" = "monitor {mode=preferred,output=eDP-1,position=auto,scale=1.6}" ]
  # A profile's rule for it (an X13 Gen 4's, hardware.lua, loaded with
  # Nova's defaults): no scale worked out.
  run hypr "monitors = { panel() }
    load_config([[
      hl.monitor({ output = \"eDP-1\", mode = \"preferred\", position = \"auto\", scale = 1.25 })
      hl.monitor({ output = \"\", mode = \"preferred\", position = \"auto\", scale = \"auto\" })
    ]])"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "${#lines[@]}" -eq 2 ]
}

@test "plugged in later: the same, and the rules made for a display by name come again after it, to win as they did" {
  run hypr "monitors = { panel() }
    load_config([[
      hl.monitor({ output = \"\", mode = \"preferred\", position = \"auto\", scale = \"auto\" })
      hl.monitor({ output = \"eDP-1\", mode = \"preferred\", position = \"auto\", scale = 1.25 })
    ]])
    print('-- plugged')
    plug(l27h())"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "${lines[2]}" = "-- plugged" ]
  [ "${lines[3]}" = "monitor {mode=2560x1440@99.95,output=desc:Lenovo Group Limited L27h-4A UPHTD4K5,position=auto,scale=1}" ]
  [ "${lines[4]}" = "monitor {mode=preferred,output=eDP-1,position=auto,scale=1.25}" ]
  [ "${#lines[@]}" -eq 5 ]
}

@test "a display a rule names (yours, a profile's, Settings') keeps it, by its connector or its description" {
  write_file "$TOGGLES/display-settings.lua" 'hl.monitor({ output = "desc:Lenovo Group Limited L27h-4A UPHTD4K5", mode = "2560x1440@74.78", position = "0x0", scale = 1.25, transform = 0 })'
  run hypr "monitors = { l27h(), display('DP-2', 'Dell Inc. DELL U2723QE 1111', { 597, 336 }, { '3840x2160@60' }) }
    load_config([[
      hl.monitor({ output = \"\", mode = \"preferred\", position = \"auto\", scale = \"auto\" })
      hl.monitor({ output = \"DP-2\", mode = \"preferred\", position = \"auto\", scale = 2 })
    ]])
    plug(display('DP-7', 'Dell Inc. DELL U2723QE 2222', { 597, 336 }, { '3840x2160@60' }))"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "${#lines[@]}" -eq 6 ]
  [ "${lines[1]}" = "monitor {mode=preferred,output=DP-2,position=auto,scale=2}" ]
  [ "${lines[2]}" = "monitor {mode=2560x1440@74.78,output=desc:Lenovo Group Limited L27h-4A UPHTD4K5,position=0x0,scale=1.25,transform=0}" ]
  # Another Dell, plugged in on DP-7, has no rule of its own, and gets one:
  # DP-2's is by its connector, Settings' L27h-4A's by its description. The
  # rules made for a display come again after it.
  [ "${lines[3]}" = "monitor {mode=preferred,output=desc:Dell Inc. DELL U2723QE 2222,position=auto,scale=1.5}" ]
  [ "${lines[4]}" = "${lines[1]}" ]
  [ "${lines[5]}" = "${lines[2]}" ]
}

@test "rules of yours made before Nova's defaults load count as much: a hyprland.lua that loads monitors.lua first" {
  run hypr "monitors = { panel(), l27h(), display('DP-2', 'Dell Inc. DELL U2723QE 1111', { 597, 336 }, { '3840x2160@60' }) }
    load([[
      hl.monitor({ output = \"\", mode = \"highrr\", position = \"auto\", scale = \"auto\" })
      hl.monitor({ output = \"desc:Lenovo Group Limited L27h-4A UPHTD4K5\", mode = \"2560x1440@74.78\", position = \"auto\", scale = 1.25 })
    ]])()
    require('default.hypr.lib')
    require('default.hypr.displays')
    require('default.hypr.toggles')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  # The L27h-4A keeps your rule: none is worked out for it after yours. The
  # Dell goes by your catch-all, its mode yours, its scale worked out.
  fails grep -q '99.95' <<<"$output"
  [ "$(grep -c 'output=desc:Dell' <<<"$output")" -eq 1 ]
  grep -qx 'monitor {mode=highrr,output=desc:Dell Inc. DELL U2723QE 1111,position=auto,scale=1.5}' <<<"$output"
  [ "$(grep 'output=desc:Lenovo' <<<"$output" | tail -1)" = "monitor {mode=2560x1440@74.78,output=desc:Lenovo Group Limited L27h-4A UPHTD4K5,position=auto,scale=1.25}" ]
}

# docs/hardware.md, "What you set wins".
@test "a catch-all of yours is yours: its mode and a set scale are kept, only preferred and auto worked out" {
  run hypr "monitors = { l27h() }
    load_config('hl.monitor({ output = \"\", mode = \"highrr\", position = \"auto\", scale = 1 })')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = "monitor {mode=highrr,output=,position=auto,scale=1}" ]
  # highrr with Nova's scale: the mode yours, the scale for its size.
  run hypr "monitors = { l27h() }
    load_config('hl.monitor({ output = \"\", mode = \"highrr\", position = \"auto\", scale = \"auto\" })')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "${lines[1]}" = "monitor {mode=highrr,output=desc:Lenovo Group Limited L27h-4A UPHTD4K5,position=auto,scale=1}" ]
  # Only the scale left to it: the mode is yours.
  run hypr "monitors = { l27h() }
    load_config('hl.monitor({ output = \"\", mode = \"1920x1080@60\", position = \"auto\", scale = \"auto\", transform = 1 })')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "${lines[1]}" = "monitor {mode=1920x1080@60,output=desc:Lenovo Group Limited L27h-4A UPHTD4K5,position=auto,scale=1,transform=1}" ]
}

@test "a rule made again for an output takes the old one's place, as in Hyprland, so the rules sent at each plug stay as many" {
  run hypr "monitors = { panel(), l27h() }
    load_config('$catch_all')
    -- The bar's switch and Settings' tries, as hyprctl eval gives them.
    for _ = 1, 30 do
      hl.monitor({ output = 'DP-9', disabled = true })
      hl.monitor({ output = 'DP-9', disabled = false, mode = 'preferred', position = 'auto', scale = 1.25 })
    end
    print('-- plugged')
    plug(display('DP-2', 'Dell Inc. DELL U2723QE 1111', { 597, 336 }, { '3840x2160@60' }))"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(sed -n '/^-- plugged/,$p' <<<"$output" | grep -c 'output=DP-9')" -eq 1 ]
  [ "$(sed -n '/^-- plugged/,$p' <<<"$output" | grep 'output=DP-9')" = "monitor {disabled=false,mode=preferred,output=DP-9,position=auto,scale=1.25}" ]
}

@test "two displays with one description are told apart by their connectors" {
  run hypr "monitors = {
      display('DP-1', 'Dell Inc. DELL P2422H', { 527, 296 }, { '1920x1080@60' }),
      display('DP-2', 'Dell Inc. DELL P2422H', { 527, 296 }, { '1920x1080@60' }) }
    load_config('$catch_all')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "${lines[1]}" = "monitor {mode=preferred,output=DP-1,position=auto,scale=1}" ]
  [ "${lines[2]}" = "monitor {mode=preferred,output=DP-2,position=auto,scale=1}" ]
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

@test "the config loads with no Hyprland displays yet, as at the session's start" {
  run hypr "load_config('$catch_all')
    print('-- plugged')
    plug(l27h())"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = "monitor {mode=preferred,output=,position=auto,scale=auto}
-- plugged
monitor {mode=2560x1440@99.95,output=desc:Lenovo Group Limited L27h-4A UPHTD4K5,position=auto,scale=1}" ]
}

@test "an output with no modes of a display (Hyprland's stand-in, one made by hand) gets no rule" {
  run hypr "monitors = { display('FALLBACK', '', { 0, 0 }, { '1920x1080@60' }, { available_modes = {} }) }
    load_config('$catch_all')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = "monitor {mode=preferred,output=,position=auto,scale=auto}" ]
}

# The workspaces of a display that goes, back when it comes back, as on a
# Mac. Hyprland brings them back itself where the display comes back on its
# connector; Nova on any connector.

@test "a display back on another connector gets its workspaces back, the one it showed in view" {
  run hypr "monitors = { panel(), l27h() }
    ws(1, 'eDP-1', true); ws(2, 'DP-5'); ws(3, 'DP-5', true)
    load_config('$catch_all')
    print('-- unplugged')
    unplug('DP-5')
    print('-- plugged into the other port')
    local back = l27h()
    back.name = 'DP-6'
    plug(back)"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(sed -n '/^-- plugged/,$p' <<<"$output" | grep -v '^monitor')" = "-- plugged into the other port
move 2 to DP-6
move 3 to DP-6
show 3 on DP-6" ]
}

@test "back on its own connector, where Hyprland has brought them back: nothing more, and nothing left to move" {
  run hypr "monitors = { panel(), l27h() }
    ws(1, 'eDP-1', true); ws(2, 'DP-5', true)
    load_config('$catch_all')
    unplug('DP-5')
    local back = l27h()
    monitors[#monitors + 1] = back
    move(2, 'DP-5')
    back.active_workspace = workspaces[2]
    print('-- plugged')
    fire('monitor.added', back)
    print('-- again, on another port')
    unplug('DP-5')
    local other = l27h()
    other.name = 'DP-6'
    plug(other)"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(sed -n '/^-- plugged/,/^-- again/p' <<<"$output" | grep -v '^monitor')" = "-- plugged
-- again, on another port" ]
  [ "$(sed -n '/^-- again/,$p' <<<"$output" | grep -v '^monitor')" = "-- again, on another port
move 2 to DP-6
show 2 on DP-6" ]
}

@test "a workspace moved by hand in between stays where it was moved, and one gone is forgotten" {
  run hypr "monitors = { panel(), l27h(), display('DP-2', 'Dell Inc. DELL U2723QE 1111', { 597, 336 }, { '3840x2160@60' }) }
    ws(1, 'eDP-1', true); ws(2, 'DP-5'); ws(3, 'DP-5'); ws(4, 'DP-5', true); ws(5, 'DP-2', true)
    load_config('$catch_all')
    unplug('DP-5')
    move(2, 'DP-2')
    forget(4)
    print('-- plugged')
    local back = l27h()
    back.name = 'DP-6'
    plug(back)"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  # 2 was moved to the Dell by hand; 4, the one the L27h-4A showed, went.
  [ "$(sed -n '/^-- plugged/,$p' <<<"$output" | grep -v '^monitor')" = "-- plugged
move 3 to DP-6" ]
}

@test "a dock's two displays going at once: each gets its own workspaces back" {
  run hypr "monitors = { panel(), l27h(), display('DP-7', 'Dell Inc. DELL U2723QE 1111', { 597, 336 }, { '3840x2160@60' }) }
    ws(1, 'eDP-1', true); ws(2, 'DP-5', true); ws(3, 'DP-7', true)
    -- Hyprland moves the first's to the next display on: the other one.
    monitors = { monitors[2], monitors[3], monitors[1] }
    load_config('$catch_all')
    unplug('DP-5')
    unplug('DP-7')
    print('-- plugged')
    local a, b = l27h(), display('DP-9', 'Dell Inc. DELL U2723QE 1111', { 597, 336 }, { '3840x2160@60' })
    a.name = 'DP-8'
    plug(a)
    plug(b)"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(sed -n '/^-- plugged/,$p' <<<"$output" | grep -v '^monitor')" = "-- plugged
move 2 to DP-8
show 2 on DP-8
move 3 to DP-9
show 3 on DP-9" ]
}

@test "what had to leave a display is remembered across a reload of the config, by this Hyprland alone" {
  run hypr "monitors = { panel(), l27h() }
    ws(1, 'eDP-1', true); ws(2, 'DP-5', true)
    load_config('$catch_all')
    unplug('DP-5')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ -f "$SCRATCH/run/nova/display-workspaces.lua" ]
  # The config loaded again, a new Lua state, with 2 on the panel.
  again="monitors = { panel() }
    ws(1, 'eDP-1', true); ws(2, 'eDP-1')
    load_config('$catch_all')
    print('-- plugged')
    local back = l27h()
    back.name = 'DP-6'
    plug(back)"
  INSTANCE=another run hypr "$again"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(sed -n '/^-- plugged/,$p' <<<"$output" | grep -v '^monitor')" = "-- plugged" ]
  run hypr "$again"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(sed -n '/^-- plugged/,$p' <<<"$output" | grep -v '^monitor')" = "-- plugged
move 2 to DP-6
show 2 on DP-6" ]
  # Taken back, it is forgotten.
  run hypr "$again"
  [ "$(sed -n '/^-- plugged/,$p' <<<"$output" | grep -v '^monitor')" = "-- plugged" ]
}

@test "the remembered file is only ever data" {
  write_file "$SCRATCH/run/nova/display-workspaces.lua" 'os.execute("touch '"$SCRATCH"'/ran") return { instance = "one", homes = { ["2"] = "desc:Lenovo Group Limited L27h-4A UPHTD4K5" } }'
  run hypr "monitors = { panel() }
    ws(1, 'eDP-1', true); ws(2, 'eDP-1')
    load_config('$catch_all')
    plug(l27h())"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ ! -e "$SCRATCH/ran" ]
  fails grep -q '^move' <<<"$output"
}

# Where the displays go: as the arrangement kept for those same displays has
# them (Settings → Displays, written into display-settings.lua by nova
# monitor), as a Mac keeps one for the desk and one for the road.

# Settings' rules as Andre's were on 12-03: the panel kept at 0x0 with the
# lid open, the L27h-4A at 0x0 when it was the only display on.
settings_rules() {
  write_file "$TOGGLES/display-settings.lua" 'hl.monitor({ output = "eDP-1", mode = "3840x2400@60", position = "0x0", scale = 2, transform = 0 })
hl.monitor({ output = "desc:Lenovo Group Limited L27h-4A UPHTD4K5", mode = "2560x1440@99.95", position = "0x0", scale = 1, transform = 0 })'"${1:+
$1}"
}

@test "displays kept where they cover each other, with no arrangement for them: the panel stays, the other goes beside it" {
  settings_rules
  run hypr "monitors = { panel(), l27h() }
    load_config('$catch_all')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "${lines[-1]}" = "monitor {mode=2560x1440@99.95,output=desc:Lenovo Group Limited L27h-4A UPHTD4K5,position=auto,scale=1,transform=0}" ]
  # Said in the journal (Hyprland's stderr), once: not again at each settle
  # after, while the rules are the same.
  grep -qxF 'nova displays: desc:Lenovo Group Limited L27h-4A UPHTD4K5 at 0x0 would cover eDP-1; put beside the others' <<<"$output"
  run hypr "monitors = { panel(), l27h() }
    load_config('$catch_all')
    nova.displays.settle()
    nova.displays.settle()"
  [ "$(grep -c 'would cover' <<<"$output")" -eq 1 ]
  # The panel stays whichever Hyprland lists first: it is the one Andre
  # looks at, and the one a laptop opens with.
  run hypr "monitors = { l27h(), panel() }
    load_config('$catch_all')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "${lines[-1]}" = "monitor {mode=2560x1440@99.95,output=desc:Lenovo Group Limited L27h-4A UPHTD4K5,position=auto,scale=1,transform=0}" ]
  fails grep -q 'output=eDP-1,position=auto' <<<"$output"
  # Each alone covers nothing.
  run hypr "monitors = { l27h() }
    load_config('$catch_all')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  fails grep -q 'output=desc:Lenovo Group Limited L27h-4A UPHTD4K5,position=auto' <<<"$output"
  # The panel's rule, held for when it comes on, has it come beside the
  # L27h-4A, not over it (settle then puts them where they go).
  [ "${lines[-1]}" = "monitor {mode=3840x2400@60,output=eDP-1,position=auto,scale=2,transform=0}" ]
}

@test "two displays kept where they cover each other, with no arrangement for them: the same one stays each time, whichever came first" {
  local lenovo="desc:Lenovo Group Limited L27h-4A UPHTD4K5" dell="desc:Dell Inc. DELL U2723QE 1111"
  # Each kept at 0x0 in Settings, used alone, never arranged together.
  write_file "$TOGGLES/display-settings.lua" 'hl.monitor({ output = "'"$lenovo"'", mode = "2560x1440@99.95", position = "0x0", scale = 1, transform = 0 })
hl.monitor({ output = "'"$dell"'", mode = "3840x2160@60", position = "0x0", scale = 2, transform = 0 })'
  # Hyprland lists them in the order they came: each plugged in again comes
  # last. The Dell stays at 0x0, and the L27h-4A goes beside it, each time.
  run hypr "dell = function() return display('DP-2', 'Dell Inc. DELL U2723QE 1111', { 597, 336 }, { '3840x2160@60' }) end
    monitors = { l27h(), dell() }
    load_config('$catch_all')
    print('loaded', rule_for(find('DP-2')).position, rule_for(find('DP-5')).position)
    unplug('DP-5')
    plug(l27h())
    print('the L27h-4A again', rule_for(find('DP-2')).position, rule_for(find('DP-5')).position)
    unplug('DP-2')
    plug(dell())
    print('the Dell again', rule_for(find('DP-2')).position, rule_for(find('DP-5')).position)
    print('covered: ' .. table.concat(covered, '; '))"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qx $'loaded\t0x0\tauto' <<<"$output"
  grep -qx $'the L27h-4A again\t0x0\tauto' <<<"$output"
  grep -qx $'the Dell again\t0x0\tauto' <<<"$output"
  [ "$(covered_line)" = "covered: " ]
  # Listed the other way round as the config loads: the same.
  run hypr "dell = function() return display('DP-2', 'Dell Inc. DELL U2723QE 1111', { 597, 336 }, { '3840x2160@60' }) end
    monitors = { dell(), l27h() }
    load_config('$catch_all')
    print('loaded', rule_for(find('DP-2')).position, rule_for(find('DP-5')).position)"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qx $'loaded\t0x0\tauto' <<<"$output"
}

@test "the arrangement kept for the displays on is where they go, plugged in or at a reload" {
  settings_rules 'if nova and nova.displays then nova.displays.arrangement({ ["eDP-1"] = "2560x240", ["desc:Lenovo Group Limited L27h-4A UPHTD4K5"] = "0x0" }) end
if nova and nova.displays then nova.displays.arrangement({ ["eDP-1"] = "0x0", ["desc:Dell Inc. DELL U2723QE 1111"] = "1920x0" }) end'
  run hypr "monitors = { panel(), l27h() }
    load_config('$catch_all')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  # The L27h-4A is at 0x0 by its own rule already; the panel is moved.
  [ "${lines[-1]}" = "monitor {mode=3840x2400@60,output=eDP-1,position=2560x240,scale=2,transform=0}" ]
  run hypr "monitors = { panel() }
    load_config('$catch_all')
    print('-- plugged')
    plug(l27h())
    print('-- unplugged')
    unplug('DP-5')
    print('-- the Dell')
    plug(display('DP-2', 'Dell Inc. DELL U2723QE 1111', { 597, 336 }, { '3840x2160@60' }))"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(sed -n '/^-- plugged/,/^-- unplugged/p' <<<"$output" | grep -c 'output=eDP-1,position=2560x240')" -eq 1 ]
  # Unplugged, the panel goes back to its own rule, Settings' again; and the
  # L27h-4A's, which would have it come over the panel, is held "auto" for
  # when it comes.
  [ "$(sed -n '/^-- unplugged/,/^-- the Dell/p' <<<"$output" | grep 'output=eDP-1' | tail -1)" = "monitor {mode=3840x2400@60,output=eDP-1,position=0x0,scale=2,transform=0}" ]
  [ "$(sed -n '/^-- unplugged/,/^-- the Dell/p' <<<"$output" | grep '^monitor' | tail -1)" = "monitor {mode=2560x1440@99.95,output=desc:Lenovo Group Limited L27h-4A UPHTD4K5,position=auto,scale=1,transform=0}" ]
  # The Dell's arrangement, with the panel where its rule has it already.
  [ "$(sed -n '/^-- the Dell/,$p' <<<"$output" | grep 'output=desc:Dell' | tail -1)" = "monitor {mode=preferred,output=desc:Dell Inc. DELL U2723QE 1111,position=1920x0,scale=1.5}" ]
}

@test "an arrangement is of every display in it: the panel switched off, or a third display on, is another" {
  settings_rules 'hl.monitor({ output = "eDP-1", disabled = true })
if nova and nova.displays then nova.displays.arrangement({ ["eDP-1"] = "2560x240", ["desc:Lenovo Group Limited L27h-4A UPHTD4K5"] = "0x0" }) end
if nova and nova.displays then nova.displays.arrangement({ ["desc:Dell Inc. DELL U2723QE 1111"] = "2560x0", ["desc:Lenovo Group Limited L27h-4A UPHTD4K5"] = "0x0" }) end'
  run hypr "monitors = { panel(), l27h(), display('DP-2', 'Dell Inc. DELL U2723QE 1111', { 597, 336 }, { '3840x2160@60' }) }
    load_config('$catch_all')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  fails grep -q 'position=2560x240' <<<"$output"
  [ "${lines[-1]}" = "monitor {mode=preferred,output=desc:Dell Inc. DELL U2723QE 1111,position=2560x0,scale=1.5}" ]
}

@test "an arrangement that is not positions by displays is left out" {
  settings_rules 'if nova and nova.displays then nova.displays.arrangement({ ["eDP-1"] = "2560x240", ["desc:Lenovo Group Limited L27h-4A UPHTD4K5"] = "here" }) end
if nova and nova.displays then nova.displays.arrangement({ "0x0", "1x1" }) end'
  run hypr "monitors = { panel(), l27h() }
    load_config('$catch_all')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  fails grep -q '2560x240' <<<"$output"
}

@test "an arrangement kept in Settings is where the displays go back to, with no reload: a display plugged in again, the lid closed and opened" {
  # Kept before: the L27h-4A right of the panel.
  write_file "$TOGGLES/display-settings.lua" 'hl.monitor({ output = "eDP-1", mode = "3840x2400@60", position = "0x0", scale = 2, transform = 0 })
hl.monitor({ output = "desc:Lenovo Group Limited L27h-4A UPHTD4K5", mode = "2560x1440@99.95", position = "1920x0", scale = 1, transform = 0 })
if nova and nova.displays and nova.displays.arrangement then nova.displays.arrangement({ ["eDP-1"] = "0x0", ["desc:Lenovo Group Limited L27h-4A UPHTD4K5"] = "1920x0" }) end'
  run hypr "monitors = { panel(), l27h() }
    load_config('$catch_all')
    -- Settings: the L27h-4A moved left of the panel, tried and kept, as nova
    -- monitor gives it (tests/unit/cli/monitor.bats).
    hl.monitor({ output = 'eDP-1', mode = '3840x2400@60', position = '2560x0', scale = 2, transform = 0 })
    hl.monitor({ output = 'desc:Lenovo Group Limited L27h-4A UPHTD4K5', mode = '2560x1440@99.95', position = '0x0', scale = 1, transform = 0 })
    if nova and nova.displays and nova.displays.arrangement_kept then nova.displays.arrangement_kept({ ['eDP-1'] = '2560x0', ['desc:Lenovo Group Limited L27h-4A UPHTD4K5'] = '0x0' }) end
    print('-- plugged again')
    unplug('DP-5')
    plug(l27h())
    print('-- the lid closed and opened')
    hl.monitor({ output = 'eDP-1', disabled = true })
    unplug('eDP-1')
    hl.monitor({ output = 'eDP-1', mode = 'preferred', position = '2560x0', scale = 2 })
    plug(panel())"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  after=$(sed -n '/^-- plugged again/,$p' <<<"$output")
  fails grep -E 'position=1920x0|output=eDP-1,position=0x0|output=eDP-1.*position=0x0' <<<"$after"
  # The last rule Hyprland has for each is where it was kept.
  [ "$(grep 'output=eDP-1' <<<"$output" | tail -1)" = "monitor {mode=preferred,output=eDP-1,position=2560x0,scale=2}" ]
  [ "$(grep 'output=desc:Lenovo' <<<"$output" | tail -1)" = "monitor {mode=2560x1440@99.95,output=desc:Lenovo Group Limited L27h-4A UPHTD4K5,position=0x0,scale=1,transform=0}" ]
}

# The bar's Display menu, through hyprctl eval, as its Model.js writes the
# call (tests/qml/monitor-test.qml), and nova monitor's "on" for a display
# Settings keeps nothing for (tests/unit/cli/monitor.bats).
switch_call() { # name on|off
  if [ "$2" = off ]; then
    echo "if nova and nova.displays and nova.displays.switch then nova.displays.switch(\"$1\", false) else hl.monitor({ output = \"$1\", disabled = true }) end"
  else
    echo "if nova and nova.displays and nova.displays.switch then nova.displays.switch(\"$1\", true) else hl.monitor({ output = \"$1\", disabled = false, mode = \"preferred\", position = \"auto\", scale = \"auto\" }) end"
  fi
}

@test "switched off and on in the bar, a display comes back at its best refresh and scale, and another on its port later is not off" {
  run hypr "monitors = { panel(), l27h() }
    load_config('$catch_all')
    print('-- off')
    $(switch_call DP-5 off)
    local d = find('DP-5')
    d.enabled = false
    fire('monitor.removed', d)
    print('-- on')
    $(switch_call DP-5 on)
    print('on ' .. rule('desc:Lenovo Group Limited L27h-4A UPHTD4K5'))
    d.enabled = true
    fire('monitor.added', d)
    print('-- another display on its port')
    unplug('DP-5')
    plug(display('DP-5', 'Dell Inc. DELL U2723QE 1111', { 597, 336 }, { '3840x2160@60' }))"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(sed -n '/^-- off/{n;p}' <<<"$output")" = "monitor {disabled=true,output=desc:Lenovo Group Limited L27h-4A UPHTD4K5}" ]
  [ "$(sed -n '/^-- on/{n;p}' <<<"$output")" = "monitor {disabled=false,mode=2560x1440@99.95,output=desc:Lenovo Group Limited L27h-4A UPHTD4K5,position=auto,scale=1}" ]
  # As Hyprland has the rule then: on.
  grep -qx 'on {disabled=false,mode=2560x1440@99.95,output=desc:Lenovo Group Limited L27h-4A UPHTD4K5,position=auto,scale=1}' <<<"$output"
  fails grep -q 'output=DP-5' <<<"$output"
  [ "$(sed -n '/^-- another/,$p' <<<"$output" | grep 'output=desc:Dell')" = "monitor {mode=preferred,output=desc:Dell Inc. DELL U2723QE 1111,position=auto,scale=1.5}" ]
}

@test "switched off and on in the bar, a display Settings keeps settings for comes back with them" {
  write_file "$TOGGLES/display-settings.lua" 'hl.monitor({ output = "desc:Lenovo Group Limited L27h-4A UPHTD4K5", mode = "2560x1440@74.78", position = "0x0", scale = 1.25, transform = 0 })'
  run hypr "monitors = { panel(), l27h() }
    load_config('$catch_all')
    $(switch_call DP-5 off)
    $(switch_call DP-5 off)
    print('-- on')
    $(switch_call DP-5 on)
    print('-- the laptop panel, by its profile rule')
    hl.monitor({ output = 'eDP-1', mode = 'preferred', position = 'auto', scale = 2 })
    $(switch_call eDP-1 off)
    print('-- on')
    $(switch_call eDP-1 on)"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(sed -n '/^-- on/{n;p}' <<<"$output" | head -1)" = "monitor {disabled=false,mode=2560x1440@74.78,output=desc:Lenovo Group Limited L27h-4A UPHTD4K5,position=0x0,scale=1.25,transform=0}" ]
  [ "$(sed -n '/^-- on/{n;p}' <<<"$output" | tail -1)" = "monitor {disabled=false,mode=preferred,output=eDP-1,position=auto,scale=2}" ]
}

@test "the lid's clamshell: the panel off and back in one eval, with the rule it had, as a reload would give it" {
  # Its profile's rule (the P1's), and Settings' scale for it, by its
  # connector as Settings keeps the panel's.
  write_file "$TOGGLES/display-settings.lua" 'hl.monitor({ output = "eDP-1", scale = 1.75 })'
  run hypr "monitors = { panel(), l27h() }
    load_config('$catch_all hl.monitor({ output = \"eDP-1\", mode = \"preferred\", position = \"auto\", scale = 2 })')
    nova.displays.panel('eDP-1', false)
    print('off ' .. rule('eDP-1'))
    nova.displays.panel('eDP-1', true)
    print('on ' .. rule('eDP-1'))"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qx 'off {disabled=true,mode=preferred,output=eDP-1,position=auto,scale=1.75}' <<<"$output"
  grep -qx 'on {disabled=false,mode=preferred,output=eDP-1,position=auto,scale=1.75}' <<<"$output"
}

@test "the lid's clamshell: a panel off at the load with no rule of its own comes back with the one worked out for it" {
  # The rule a load without the clamshell's file gives the panel.
  run hypr "monitors = { panel(), l27h() }
    load_config('$catch_all')
    print('fresh ' .. rule('eDP-1'))"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  fresh=$(sed -n 's/^fresh {\(.*\)}$/\1/p' <<<"$output" | sed 's/disabled=false,//')
  [ -n "$fresh" ]
  write_file "$TOGGLES/internal-monitor-clamshell.lua" 'hl.monitor({ output = "eDP-1", disabled = true })'
  run hypr "monitors = { panel(), l27h() }
    find('eDP-1').enabled = false
    load_config('$catch_all')
    print('off ' .. rule('eDP-1'))
    nova.displays.panel('eDP-1', true)
    print('on ' .. rule('eDP-1'))"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qx 'off {disabled=true,output=eDP-1}' <<<"$output"
  on=$(sed -n 's/^on {\(.*\)}$/\1/p' <<<"$output")
  [ "$on" = "disabled=false,$fresh" ] || { echo "on: $on"; echo "fresh: $fresh"; false; }
}

@test "switched off in the bar, a display whose description starts another's goes off alone" {
  # The same model twice, one without a serial: "desc:" of the one without
  # would name both, so it is matched by its connector.
  run hypr "monitors = { panel(), display('DP-5', 'Dell Inc. DELL P2422H', { 527, 296 }, { '1920x1080@60' }),
      display('DP-6', 'Dell Inc. DELL P2422H 7XYZ123', { 527, 296 }, { '1920x1080@60' }) }
    load_config('$catch_all')
    print('keys', nova.displays.key(find('DP-5'), monitors), nova.displays.key(find('DP-6'), monitors))
    print('-- off')
    $(switch_call DP-5 off)
    local d = find('DP-5')
    d.enabled = false
    fire('monitor.removed', d)"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qx $'keys\tDP-5\tdesc:Dell Inc. DELL P2422H 7XYZ123' <<<"$output"
  [ "$(sed -n '/^-- off/{n;p}' <<<"$output")" = "monitor {disabled=true,output=DP-5}" ]
  # Nothing that names the one with a serial turns it off.
  fails grep -q 'disabled=true,output=desc:' <<<"$output"
  grep -q 'output=desc:Dell Inc. DELL P2422H 7XYZ123,' <<<"$output"
  fails grep -q 'output=desc:Dell Inc. DELL P2422H,' <<<"$output"
}

@test "two of a model with no serial: one switched off alone keeps the other dark when it comes, until it is switched on" {
  # Nova cannot tell them apart (docs/hardware.md, the exception for two
  # of a model with no serial): the rule that keeps the first off names the
  # second too. Switched on in the bar, the second is matched by its
  # connector, which wins over the description.
  run hypr "monitors = { panel(), display('DP-5', 'Dell Inc. DELL P2422H', { 527, 296 }, { '1920x1080@60' }) }
    load_config('$catch_all')
    print('-- off')
    $(switch_call DP-5 off)
    local d = find('DP-5')
    d.enabled = false
    fire('monitor.removed', d)
    print('-- the other plugged in')
    plug(display('DP-6', 'Dell Inc. DELL P2422H', { 527, 296 }, { '1920x1080@60' }))
    print('-- on')
    $(switch_call DP-6 on)"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(sed -n '/^-- off/{n;p}' <<<"$output")" = "monitor {disabled=true,output=desc:Dell Inc. DELL P2422H}" ]
  [ "$(sed -n '/^-- on/{n;p}' <<<"$output")" = "monitor {disabled=false,mode=preferred,output=DP-6,position=auto,scale=1}" ]
}

# The positions of the displays as Hyprland would have them after the rules
# printed: the last rule for each output, by its position.
last_positions() {
  grep '^monitor ' <<<"$output" | grep -v 'output=,' | sed -E 's/.*output=([^,]*),.*position=([^,}]*).*/\1|\2/' |
    awk -F'|' '{ last[$1] = $2 } END { for (o in last) print o " " last[o] }' | sort
}

@test "an arrangement kept at one scale and shown at another: the displays stay edge to edge, neither covering the other nor apart" {
  local lenovo="desc:Lenovo Group Limited L27h-4A UPHTD4K5"
  # The L27h-4A right of the panel, kept with the panel at 2; the panel at
  # 1.6 since, from the bar: 2400 wide, where it was 1920.
  write_file "$TOGGLES/display-settings.lua" 'hl.monitor({ output = "eDP-1", mode = "3840x2400@60", position = "0x0", scale = 1.6, transform = 0 })
hl.monitor({ output = "'"$lenovo"'", mode = "2560x1440@99.95", position = "1920x0", scale = 1, transform = 0 })
if nova and nova.displays then nova.displays.arrangement({ ["eDP-1"] = "0x0", ["'"$lenovo"'"] = "1920x0" }) end'
  run hypr "monitors = { panel(), l27h() }
    load_config('$catch_all')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(last_positions)" = "$lenovo 2400x0
eDP-1 0x0" ]
  # Left of the panel, the L27h-4A at 1.25 since: 2048 wide, where it was
  # 2560; the panel comes against it.
  write_file "$TOGGLES/display-settings.lua" 'hl.monitor({ output = "eDP-1", mode = "3840x2400@60", position = "2560x0", scale = 2, transform = 0 })
hl.monitor({ output = "'"$lenovo"'", mode = "2560x1440@99.95", position = "0x0", scale = 1.25, transform = 0 })
if nova and nova.displays then nova.displays.arrangement({ ["eDP-1"] = "2560x0", ["'"$lenovo"'"] = "0x0" }) end'
  run hypr "monitors = { panel(), l27h() }
    load_config('$catch_all')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(last_positions)" = "$lenovo 0x0
eDP-1 2048x0" ]
  # Above the panel, turned on its side since: 2560 tall, where it was 1440.
  write_file "$TOGGLES/display-settings.lua" 'hl.monitor({ output = "eDP-1", mode = "3840x2400@60", position = "0x1440", scale = 2, transform = 0 })
hl.monitor({ output = "'"$lenovo"'", mode = "2560x1440@99.95", position = "0x0", scale = 1, transform = 1 })
if nova and nova.displays then nova.displays.arrangement({ ["eDP-1"] = "0x1440", ["'"$lenovo"'"] = "0x0" }) end'
  run hypr "monitors = { panel(), l27h() }
    load_config('$catch_all')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(last_positions)" = "$lenovo 0x0
eDP-1 0x2560" ]
  # Shown at the sizes it was kept at, nothing moves.
  write_file "$TOGGLES/display-settings.lua" 'hl.monitor({ output = "eDP-1", mode = "3840x2400@60", position = "0x0", scale = 2, transform = 0 })
hl.monitor({ output = "'"$lenovo"'", mode = "2560x1440@99.95", position = "1920x0", scale = 1, transform = 0 })
if nova and nova.displays then nova.displays.arrangement({ ["eDP-1"] = "0x0", ["'"$lenovo"'"] = "1920x0" }) end'
  run hypr "monitors = { panel(), l27h() }
    load_config('$catch_all')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "${#lines[@]}" -eq 3 ]
}

@test "three displays, one beside a display and under another: it stays under the one Settings put it under" {
  local lenovo="desc:Lenovo Group Limited L27h-4A UPHTD4K5" dell="desc:Dell Inc. DELL P2422H 7XYZ123"
  # The panel right of the L27h-4A, kept at 2 (1920x1200); the Dell under
  # the panel, its left edge in line with the panel's, and beside the
  # L27h-4A too, as that reaches down to 1440. The panel at 1.6 since:
  # 1500 tall.
  write_file "$TOGGLES/display-settings.lua" 'hl.monitor({ output = "'"$lenovo"'", mode = "2560x1440@99.95", position = "0x0", scale = 1, transform = 0 })
hl.monitor({ output = "eDP-1", mode = "3840x2400@60", position = "2560x0", scale = 1.6, transform = 0 })
hl.monitor({ output = "'"$dell"'", mode = "1920x1080@60", position = "2560x1200", scale = 1, transform = 0 })
if nova and nova.displays then nova.displays.arrangement({ ["'"$lenovo"'"] = "0x0", ["eDP-1"] = "2560x0", ["'"$dell"'"] = "2560x1200" }) end'
  run hypr "monitors = { panel(), l27h(), display('DP-6', 'Dell Inc. DELL P2422H 7XYZ123', { 527, 296 }, { '1920x1080@60' }) }
    load_config('$catch_all')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(last_positions)" = "$dell 2560x1500
$lenovo 0x0
eDP-1 2560x0" ]
  # The panel at 2.5 (1536x960): the Dell comes up against it.
  sed -i 's/scale = 1.6/scale = 2.5/' "$TOGGLES/display-settings.lua"
  run hypr "monitors = { panel(), l27h(), display('DP-6', 'Dell Inc. DELL P2422H 7XYZ123', { 527, 296 }, { '1920x1080@60' }) }
    load_config('$catch_all')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(last_positions)" = "$dell 2560x960
$lenovo 0x0
eDP-1 2560x0" ]
}

# The rule worked out for each display, remembered from one session to the
# next (display-modes.tsv), and made as the config loads, before the display
# comes: it lights at its best refresh and scale at once, not at the
# catch-all's mode and then again a moment later.

@test "a display's worked-out rule is remembered, and made as the next config loads, before the display comes" {
  modes=$SCRATCH/home/.local/state/nova/display-modes.tsv
  run hypr "monitors = { panel(), l27h() }
    load_config('$catch_all')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ -f "$modes" ]
  # The next session: no display on yet as the config loads.
  run hypr "load_config('$catch_all')
    print('-- plugged')
    plug(l27h())"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  loaded=$(sed '/^-- plugged/,$d' <<<"$output")
  grep -qx 'monitor {mode=2560x1440@99.95,output=desc:Lenovo Group Limited L27h-4A UPHTD4K5,position=auto,scale=1}' <<<"$loaded"
  grep -qx 'monitor {mode=preferred,output=eDP-1,position=auto,scale=2}' <<<"$loaded"
  [ "$(wc -l <<<"$loaded")" -eq 3 ]
  # Plugged in, the same rule: nothing new to remember, nothing written.
  touch -d '2000-01-01' "$modes"
  run hypr "monitors = { panel(), l27h() }
    load_config('$catch_all')"
  [ "$(stat -c %Y "$modes")" -eq "$(date -d '2000-01-01' +%s)" ]
  # Another catch-all of yours: none is made, until worked out from it.
  run hypr "load_config('hl.monitor({ output = \"\", mode = \"highrr\", position = \"auto\", scale = \"auto\" })')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = "monitor {mode=highrr,output=,position=auto,scale=auto}" ]
  # A rule of Settings' for the L27h-4A: its own, not the remembered one.
  write_file "$TOGGLES/display-settings.lua" 'hl.monitor({ output = "desc:Lenovo Group Limited L27h-4A UPHTD4K5", mode = "2560x1440@74.78", position = "auto", scale = 1.25, transform = 0 })'
  run hypr "load_config('$catch_all')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  fails grep -q '99.95' <<<"$output"
  grep -qx 'monitor {mode=preferred,output=eDP-1,position=auto,scale=2}' <<<"$output"
}

@test "only displays known by make, model and serial, and the laptop's panel, are remembered, and only Nova's keys" {
  modes=$SCRATCH/home/.local/state/nova/display-modes.tsv
  run hypr "monitors = {
      display('DP-1', 'Dell Inc. DELL P2422H', { 527, 296 }, { '1920x1080@60' }),
      display('DP-2', 'Dell Inc. DELL P2422H', { 527, 296 }, { '1920x1080@60' }) }
    load_config('$catch_all')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ ! -e "$modes" ]
  # A catch-all of yours with more than Nova's keys and values in it:
  # nothing written.
  for extra in 'extra = { 1 }' 'icc = \"/tmp/x.icc\"' 'mirror = \"eDP-1\"' 'scale = 99'; do
    run hypr "monitors = { l27h() }
      load_config('hl.monitor({ output = \"\", mode = \"preferred\", position = \"auto\", scale = \"auto\", $extra })')"
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    [ ! -e "$modes" ] || { echo "$extra: $(cat "$modes")"; false; }
  done
  # Settings of the shapes Hyprland takes are, and come back the same.
  run hypr "monitors = { l27h() }
    load_config('hl.monitor({ output = \"\", mode = \"preferred\", position = \"auto-right\", scale = \"auto\", bitdepth = 10, vrr = 1, cm = \"wide\" })')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(sed 1d "$modes")" = "desc:Lenovo Group Limited L27h-4A UPHTD4K5	bitdepth=10,cm=wide,mode=preferred,position=auto-right,scale=auto,vrr=1	bitdepth=10	cm=wide	mode=2560x1440@99.95	position=auto-right	scale=1	vrr=1" ]
  run hypr "load_config('hl.monitor({ output = \"\", mode = \"preferred\", position = \"auto-right\", scale = \"auto\", bitdepth = 10, vrr = 1, cm = \"wide\" })')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qx 'monitor {bitdepth=10,cm=wide,mode=2560x1440@99.95,output=desc:Lenovo Group Limited L27h-4A UPHTD4K5,position=auto-right,scale=1,vrr=1}' <<<"$output"
}

# display-modes.tsv is the session's own, but the config must load whatever
# it holds: read as text, never run, and a line with anything Nova does not
# write left out.

@test "the remembered modes are data: a file of code is never run, not even one that never ends" {
  local state=$SCRATCH/home/.local/state/nova
  mkdir -p "$state"
  # As code, in the file's place and in a .lua beside it.
  printf '%s\n' 'while true do end' >"$state/display-modes.tsv"
  cp "$state/display-modes.tsv" "$state/display-modes.lua"
  # Hyprland would hang at the load: here, a config that runs on past fifty
  # million steps is stopped, and says so.
  run hypr "debug.sethook(function() print('-- still running'); error('stopped') end, '', 50000000)
    load_config('$catch_all')
    debug.sethook()
    print('-- loaded')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  fails grep -q '^-- still running' <<<"$output"
  [ "$output" = "monitor {mode=preferred,output=,position=auto,scale=auto}
-- loaded" ]
}

@test "a remembered rule with a key Nova does not write is left out whole: disabled, mirror, or a value of the wrong shape" {
  local state=$SCRATCH/home/.local/state/nova from='mode=preferred,position=auto,scale=auto'
  mkdir -p "$state"
  # What an older file would have held, as code.
  write_file "$state/display-modes.lua" 'return {
  { output = "eDP-1", from = "'"$from"'", rule = { output = "eDP-1", mode = "preferred", position = "auto", scale = 2, disabled = true } },
}'
  {
    printf '%s\n' '# A comment, a blank line, and a line that is not one'
    printf '\n%s\n' 'nothing'
    printf '%s\t%s\t%s\n' \
      eDP-1 "$from" 'disabled=true	mode=preferred	position=auto	scale=2' \
      'desc:Dell Inc. DELL P2422H 7XYZ123' "$from" 'mirror=eDP-1	mode=1920x1080@60	position=auto	scale=1' \
      'desc:Wide' "$from" 'mode=1920x1080@60	position=auto	scale=huge' \
      'desc:Rotated' "$from" 'mode=1920x1080@60	position=auto	scale=1	transform=9' \
      'desc:Twice' "$from" 'mode=1920x1080@60	mode=800x600@60	scale=1' \
      'DP-3' "$from" 'mode=1920x1080@60	position=auto	scale=1' \
      'desc:Kept' "$from" 'mode=1920x1080@60	position=-1920x0	scale=1.25	transform=1'
  } >"$state/display-modes.tsv"
  run hypr "load_config('$catch_all')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = "monitor {mode=preferred,output=,position=auto,scale=auto}
monitor {mode=1920x1080@60,output=desc:Kept,position=-1920x0,scale=1.25,transform=1}" ]
}

# The scale keys and the bar's scale (nova-hyprland-monitor-scaling), through
# hyprctl eval, as it writes the call (tests/unit/cli/monitor-scaling.bats).
scale_call() { # display mode scale
  echo "if nova and nova.displays and nova.displays.set_scale then nova.displays.set_scale(\"$1\", $3) else hl.monitor({ output = \"$1\", mode = \"$2\", position = \"auto\", scale = $3 }) end"
}

@test "the scale key changes that display alone, where it is, and the displays are settled after it" {
  local lenovo="desc:Lenovo Group Limited L27h-4A UPHTD4K5"
  write_file "$TOGGLES/display-settings.lua" 'hl.monitor({ output = "eDP-1", mode = "3840x2400@60", position = "0x0", scale = 2, transform = 0 })
hl.monitor({ output = "'"$lenovo"'", mode = "2560x1440@99.95", position = "1920x0", scale = 1, transform = 0 })
if nova and nova.displays then nova.displays.arrangement({ ["eDP-1"] = "0x0", ["'"$lenovo"'"] = "1920x0" }) end'
  run hypr "monitors = { panel(), l27h() }
    load_config('$catch_all')
    print('-- the scale key on the panel')
    $(scale_call eDP-1 3840x2400@60 1.6)"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  # The panel at 1.6 where Settings has it, not "auto"; the L27h-4A against
  # its new right edge.
  [ "$(sed -n '/^-- the scale key/,$p' <<<"$output" | grep 'output=eDP-1' | head -1)" = "monitor {disabled=false,mode=3840x2400@60,output=eDP-1,position=0x0,scale=1.6,transform=0}" ]
  [ "$(last_positions)" = "$lenovo 2400x0
eDP-1 0x0" ]
  fails grep -q 'position=auto,scale=1.6' <<<"$output"
  # A display with no rule of its own: its worked-out rule at the new scale,
  # by its make, model and serial, nothing for its port.
  rm "$TOGGLES/display-settings.lua"
  run hypr "monitors = { panel(), l27h() }
    load_config('$catch_all')
    print('-- the scale key on the L27h-4A')
    $(scale_call DP-5 2560x1440@99.946 1.25)"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(sed -n '/^-- the scale key/{n;p}' <<<"$output")" = "monitor {disabled=false,mode=2560x1440@99.95,output=$lenovo,position=auto,scale=1.25}" ]
  fails grep -q 'output=DP-5' <<<"$output"
}

@test "a rule is noted once Hyprland has taken it, and only one it takes" {
  run hypr "monitors = { panel(), l27h() }
    load_config('$catch_all')
    hl.monitor({ output = 'eDP-1', mode = 'preferred', position = 'auto', scale = 2 })
    refuse = true
    print('refused', (pcall(hl.monitor, { output = 'DP-5', mode = '1920x1080@60', position = 'auto', scale = 1 })))
    refuse = false
    hl.monitor({ output = 5, mode = 'preferred', position = 'auto', scale = 1 })
    hl.monitor({ mode = 'highrr', position = 'auto', scale = 1 })
    hl.monitor('eDP-1')
    local rules = require('default.hypr.monitor-rules')
    for _, spec in ipairs(rules.made) do print('made', spec.output, spec.mode) end
    print('catch-all', rules.catch_all.mode)"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qx $'refused\tfalse' <<<"$output"
  # Not the rule that failed; one by a number, as Hyprland reads it; and the
  # catch-all as it was, not a rule with no output.
  [ "$(grep '^made' <<<"$output")" = "$(printf 'made\t%s\t%s\n' eDP-1 preferred 5 preferred)" ] ||
    { grep '^made' <<<"$output"; false; }
  grep -qx $'catch-all\tpreferred' <<<"$output"
}

@test "settling the displays as the config loads fails: it says so, and the config loads to its end" {
  run hypr "monitors = { panel(), l27h() }
    load_config('$catch_all; hl.get_monitors = function() error(\"no displays to read\") end')
    print('-- loaded to its end')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -q '^nova displays: .*no displays to read' <<<"$output"
  [ "${lines[-1]}" = "-- loaded to its end" ]
}

@test "a rule made again for an output is the old one with the keys it names changed, as Hyprland makes it" {
  run hypr "monitors = { panel(), l27h() }
    load_config('$catch_all')
    hl.monitor({ output = 'DP-9', mode = '1920x1080@60', position = '0x0', scale = 1.25 })
    hl.monitor({ output = 'DP-9', disabled = true })
    hl.monitor({ output = '', scale = 2 })
    local rules = require('default.hypr.monitor-rules')
    local function show(spec)
      local keys = {}
      for key in pairs(spec) do keys[#keys + 1] = key end
      table.sort(keys)
      for index, key in ipairs(keys) do keys[index] = key .. '=' .. tostring(spec[key]) end
      return '{' .. table.concat(keys, ',') .. '}'
    end
    print('made', show(rules.made[#rules.made]))
    print('hyprland', rule('DP-9'))
    print('catch-all', show(rules.catch_all))"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qx $'made\t{disabled=true,mode=1920x1080@60,output=DP-9,position=0x0,scale=1.25}' <<<"$output"
  grep -qx $'hyprland\t{disabled=true,mode=1920x1080@60,output=DP-9,position=0x0,scale=1.25}' <<<"$output"
  grep -qx $'catch-all\t{mode=preferred,output=,position=auto,scale=2}' <<<"$output"
}

# Never one display over another, at any step: as a display comes, before
# the config has settled it (Hyprland puts it where the rule it holds says),
# and after. Settings would draw such a layout as it is, one box on the
# other, and Hyprland calls it invalid.

covered_line() { grep '^covered:' <<<"$output"; }

@test "plugged in, taken away and plugged in again, no display is ever over another" {
  settings_rules 'if nova and nova.displays then nova.displays.arrangement({ ["eDP-1"] = "2560x240", ["desc:Lenovo Group Limited L27h-4A UPHTD4K5"] = "0x0" }) end'
  run hypr "monitors = { panel() }
    load_config('$catch_all')
    lay_out('loaded')
    plug(l27h())
    unplug('DP-5')
    plug(l27h())
    print('covered: ' .. table.concat(covered, '; '))
    print('panel ' .. find('eDP-1').name, rule_for(find('eDP-1')).position, rule_for(find('DP-5')).position)"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(covered_line)" = "covered: " ]
  # And where the arrangement has them, once settled.
  grep -qx $'panel eDP-1\t2560x240\t0x0' <<<"$output"
}

@test "Nova tells Settings when it moves or rescales the displays, and not when nothing changes" {
  settings_rules 'if nova and nova.displays then nova.displays.arrangement({ ["eDP-1"] = "2560x240", ["desc:Lenovo Group Limited L27h-4A UPHTD4K5"] = "0x0" }) end'
  run hypr "monitors = { panel(), l27h() }
    load_config('$catch_all')
    print('loaded', table.concat(events, ','))
    events = {}
    nova.displays.settle()
    print('again', table.concat(events, ','))
    $(scale_call eDP-1 3840x2400@60 1.6)
    print('scale', table.concat(events, ','))"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qx $'loaded\tnova-displays' <<<"$output"
  grep -qx $'again\t' <<<"$output"
  grep -qx $'scale\tnova-displays' <<<"$output"
  # The lid opened, or a wake: the clamshell gives the panel its scale back
  # (nova-hyprland-monitor-clamshell's eval). Nothing moves, and Settings is
  # told all the same, once.
  run hypr "monitors = { panel() }
    load_config('$catch_all')
    events = {}
    hl.monitor({ output = 'eDP-1', mode = 'preferred', position = 'auto', scale = 1.6 }); if nova and nova.displays and nova.displays.changed then nova.displays.changed() end
    print('lid', table.concat(events, ','))"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qx $'lid\tnova-displays' <<<"$output"
}

@test "a change from Settings or the lid's clamshell, after the arrangement has moved a display, leaves none over another" {
  local lenovo="desc:Lenovo Group Limited L27h-4A UPHTD4K5"
  settings_rules 'if nova and nova.displays then nova.displays.arrangement({ ["eDP-1"] = "2560x240", ["'"$lenovo"'"] = "0x0" }) end'
  # The lid opened: the clamshell gives the panel its scale back at the
  # place Settings keeps for it (0x0), as nova-hyprland-monitor-clamshell
  # does; and Settings, a change to the panel's scale, its rule at its kept
  # place, with no arrangement waiting (nova monitor's propose).
  run hypr "monitors = { panel(), l27h() }
    load_config('$catch_all')
    lay_out('loaded')
    hl.monitor({ output = 'eDP-1', mode = 'preferred', position = '0x0', scale = 2 }); if nova and nova.displays and nova.displays.changed then nova.displays.changed() end
    lay_out('lid opened')
    hl.monitor({ output = 'eDP-1', disabled = false, mode = '3840x2400@60', position = '0x0', scale = 1.6, transform = 0 })
    if nova and nova.displays and nova.displays.changed then nova.displays.changed() end
    lay_out('scale from Settings')
    print('covered: ' .. table.concat(covered, '; '))
    print('at', rule_for(find('eDP-1')).position, rule_for(find('DP-5')).position)"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(covered_line)" = "covered: " ]
  grep -qx $'at\t2560x240\t0x0' <<<"$output"
}

@test "switched on in the bar after another display grew, a display comes where it fits, never over the other" {
  local lenovo="desc:Lenovo Group Limited L27h-4A UPHTD4K5"
  # The L27h-4A right of the panel, kept with the panel at 2 (1920 wide).
  write_file "$TOGGLES/display-settings.lua" 'hl.monitor({ output = "eDP-1", mode = "3840x2400@60", position = "0x0", scale = 2, transform = 0 })
hl.monitor({ output = "'"$lenovo"'", mode = "2560x1440@99.95", position = "1920x0", scale = 1, transform = 0 })
if nova and nova.displays then nova.displays.arrangement({ ["eDP-1"] = "0x0", ["'"$lenovo"'"] = "1920x0" }) end'
  # Off in the bar; the panel at 1.6 from the scale key (2400 wide); on.
  run hypr "monitors = { panel(), l27h() }
    load_config('$catch_all')
    lay_out('loaded')
    $(switch_call DP-5 off)
    local d = find('DP-5')
    d.enabled = false
    fire('monitor.removed', d)
    lay_out('off')
    $(scale_call eDP-1 3840x2400@60 1.6)
    lay_out('panel at 1.6')
    $(switch_call DP-5 on)
    d.enabled = true
    lay_out('switched on')
    fire('monitor.added', d)
    lay_out('settled')
    print('covered: ' .. table.concat(covered, '; '))
    print('at', rule_for(find('eDP-1')).position, rule_for(d).position)"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(covered_line)" = "covered: " ]
  grep -qx $'at\t0x0\t2400x0' <<<"$output"
}

@test "a rule of yours with the preferred mode, held for a display not on, is sized as that display: it never lights over another" {
  local lenovo="desc:Lenovo Group Limited L27h-4A UPHTD4K5"
  # monitors.lua: the L27h-4A left of the panel, but 1000 to the left where
  # it is 2560 wide, so it would cover the panel's first 1560. Its corner is
  # not on the panel: taken as a point there, it covers nothing.
  local mine='hl.monitor({ output = "", mode = "preferred", position = "auto", scale = "auto" }) hl.monitor({ output = "eDP-1", mode = "preferred", position = "0x0", scale = 2 }) hl.monitor({ output = "'"$lenovo"'", mode = "preferred", position = "-1000x0", scale = 1 })'
  # Plugged in the first time it is new, and Nova moves it a moment after
  # it lights; taken away and plugged in again, it comes beside the panel at
  # once, never over it.
  run hypr "monitors = { panel() }
    load_config('$mine')
    plug(l27h())
    print('first: ' .. table.concat(covered, '; '))
    covered = {}
    unplug('DP-5')
    plug(l27h())
    print('covered: ' .. table.concat(covered, '; '))
    print('at', rule_for(find('eDP-1')).position, rule_for(find('DP-5')).position)"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qx 'first: plugged DP-5: eDP-1 and DP-5 at 0x0, -1000x0' <<<"$output"
  [ "$(covered_line)" = "covered: " ]
  grep -qx $'at\t0x0\tauto' <<<"$output"
  # The panel listed off, with the L27h-4A on where the panel's rule has the
  # panel come over it (the lid opened, as the config loads again without
  # the clamshell's rule): the panel comes beside it, then where it goes.
  mine='hl.monitor({ output = "", mode = "preferred", position = "auto", scale = "auto" }) hl.monitor({ output = "eDP-1", mode = "preferred", position = "-1000x0", scale = 2 }) hl.monitor({ output = "'"$lenovo"'", mode = "preferred", position = "0x0", scale = 1 })'
  run hypr "local p = panel()
    p.enabled = false
    monitors = { l27h(), p }
    load_config('$mine')
    p.enabled = true
    lay_out('panel on')
    fire('monitor.added', p)
    lay_out('settled')
    print('covered: ' .. table.concat(covered, '; '))
    print('at', rule_for(p).position, rule_for(find('DP-5')).position)"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(covered_line)" = "covered: " ]
  grep -qx $'at\t-1000x0\tauto' <<<"$output"
}

# Sizes as Hyprland makes them (Monitor.cpp): a scale that does not divide
# the mode into whole pixels moves to the nearest 1/120 step that does, and
# the size is rounded. Worked out from the scale as written, a display put
# against another covers it, or one taken to cover another does not.

@test "a scale Hyprland moves to a step (1.67, written by hand) puts the display next to it where Hyprland has it, not over it" {
  local lenovo="desc:Lenovo Group Limited L27h-4A UPHTD4K5"
  # 2560 / 1.67 is 1532.9; Hyprland takes 200/120, and the L27h-4A is 1536
  # wide.
  write_file "$TOGGLES/display-settings.lua" 'hl.monitor({ output = "'"$lenovo"'", mode = "2560x1440@99.95", position = "0x0", scale = 1.67, transform = 0 })
hl.monitor({ output = "eDP-1", mode = "3840x2400@60", position = "1536x0", scale = 2, transform = 0 })
if nova and nova.displays then nova.displays.arrangement({ ["eDP-1"] = "1536x0", ["'"$lenovo"'"] = "0x0" }) end'
  run hypr "monitors = { panel(), l27h() }
    load_config('$catch_all')
    lay_out('loaded')
    print('covered: ' .. table.concat(covered, '; '))
    print('at', rule_for(find('eDP-1')).position, rule_for(find('DP-5')).position)"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(covered_line)" = "covered: " ]
  grep -qx $'at\t1536x0\t0x0' <<<"$output"
}

@test "a scale key's step written short (1.33333) covers nothing it does not, and moves nothing" {
  local lenovo="desc:Lenovo Group Limited L27h-4A UPHTD4K5" dell="desc:Dell Inc. DELL 1907FP ABC"
  # The Dell at 125% from the key is 1280 / (160/120) = 960 wide: the
  # L27h-4A, against it at 960x300, covers none of it.
  write_file "$TOGGLES/display-settings.lua" 'hl.monitor({ output = "'"$dell"'", mode = "1280x1024@60", position = "0x0", scale = 1, transform = 0 })
hl.monitor({ output = "'"$lenovo"'", mode = "2560x1440@99.95", position = "1280x300", scale = 1, transform = 0 })
if nova and nova.displays then nova.displays.arrangement({ ["'"$dell"'"] = "0x0", ["'"$lenovo"'"] = "1280x300" }) end'
  run hypr "dell = function() return display('DP-2', 'Dell Inc. DELL 1907FP ABC', { 376, 301 }, { '1280x1024@60' }) end
    monitors = { dell(), l27h() }
    load_config('$catch_all')
    $(scale_call DP-2 1280x1024@60 1.33333)
    lay_out('after the key')
    nova.displays.settle()
    lay_out('settled again')
    print('covered: ' .. table.concat(covered, '; '))
    print('at', rule_for(find('DP-2')).position, rule_for(find('DP-5')).position)"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(covered_line)" = "covered: " ]
  fails grep -q 'would cover' <<<"$output"
  grep -qx $'at\t0x0\t960x300' <<<"$output"
}
