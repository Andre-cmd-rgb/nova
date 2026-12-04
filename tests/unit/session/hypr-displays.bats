#!/usr/bin/env bats

# Displays plugged in and taken away (data/hypr/displays.lua), against a
# stand-in for Hyprland's Lua API: hl.get_monitors() answers from `monitors`,
# plug() and unplug() run the handlers the config gave hl.on() as Hyprland
# would, and every rule Hyprland is given is printed, in order.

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
  HOME=$SCRATCH/home NOVA_PATH=$SCRATCH/nova XDG_RUNTIME_DIR=$SCRATCH/run lua -e '
    local function show(v)
      if type(v) ~= "table" then return tostring(v) end
      local keys = {}
      for k in pairs(v) do keys[#keys + 1] = k end
      table.sort(keys)
      local parts = {}
      for _, k in ipairs(keys) do parts[#parts + 1] = k .. "=" .. show(v[k]) end
      return "{" .. table.concat(parts, ",") .. "}"
    end
    monitors, handlers = {}, {}
    hl = setmetatable({
      monitor = function(spec) print("monitor " .. show(spec)) end,
      on = function(event, fn)
        handlers[event] = handlers[event] or {}
        table.insert(handlers[event], fn)
      end,
      get_monitors = function() return monitors end,
    }, { __index = function() return function() end end })
    local function fire(event, ...)
      for _, fn in ipairs(handlers[event] or {}) do fn(...) end
    end
    -- A display as Hyprland has it: modes "WxH@rate", the preferred one first.
    function display(name, description, mm, modes, extra)
      local d = { name = name, description = description, physical_width = mm[1], physical_height = mm[2],
        available_modes = {}, enabled = true }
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
      fire("monitor.added", d)
    end
    function unplug(name)
      for i, d in ipairs(monitors) do
        if d.name == name then
          table.remove(monitors, i)
          fire("monitor.removed", d)
          return
        end
      end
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
  # The catch-all as monitors.lua makes it, then the L27h-4A's own: 2560x1440
  # at 99.95 Hz, not its preferred mode's 59.95, and at 1, a 27" 1440p
  # display's 109 to the inch. The laptop's panel has one mode, and its scale
  # stays Hyprland's.
  [ "${lines[0]}" = "monitor {mode=preferred,output=,position=auto,scale=auto}" ]
  [ "${lines[1]}" = "monitor {mode=2560x1440@99.95,output=desc:Lenovo Group Limited L27h-4A UPHTD4K5,position=auto,scale=1}" ]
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

@test "a catch-all of yours is yours: another mode or a set scale is left to Hyprland" {
  run hypr "monitors = { l27h() }
    load_config('hl.monitor({ output = \"\", mode = \"highrr\", position = \"auto\", scale = 1 })')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = "monitor {mode=highrr,output=,position=auto,scale=1}" ]
  # Only the scale left to it: the mode is yours.
  run hypr "monitors = { l27h() }
    load_config('hl.monitor({ output = \"\", mode = \"1920x1080@60\", position = \"auto\", scale = \"auto\", transform = 1 })')"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "${lines[1]}" = "monitor {mode=1920x1080@60,output=desc:Lenovo Group Limited L27h-4A UPHTD4K5,position=auto,scale=1,transform=1}" ]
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
# 1080 lines or more where it says no size of a desk's display.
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
