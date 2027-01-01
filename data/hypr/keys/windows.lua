-- Windows, their groups, workspaces and displays.
--
-- Number keys are bound by keycode (code:10 is 1, through code:19 for 0), and
-- - and = by code:20 and code:21, so they are the same keys in every layout.

local dsp = hl.dsp

-- The keys below that take more than one step of Hyprland's are Lua functions
-- rather than scripts, so that a press starts no process. They are in
-- nova.actions, by which SUPER + K runs them too.

-- Every window asked to close, as its close button would, then the first
-- workspace, for whatever opens next.
function nova.actions.window_close_all()
  for _, window in ipairs(hl.get_windows()) do
    hl.dispatch(dsp.window.close({ window = window }))
  end
  hl.dispatch(dsp.focus({ workspace = "1" }))
end

local function focused()
  local window = hl.get_active_window()
  return window and window.mapped and window or nil
end

-- The window believes it is full screen while it stays in its tile, so a
-- video or a game fills only that.
function nova.actions.window_tiled_fullscreen_toggle()
  local window = focused()
  if not window then return end
  hl.dispatch(dsp.window.fullscreen_state({ internal = 0, client = window.fullscreen_client == 2 and 0 or 2 }))
end

-- The window floats in the middle, on top and on every workspace; or, one that
-- does already, goes back into the tiling. Out of full screen first, where
-- Hyprland neither sizes nor pins a window.
function nova.actions.window_pop()
  local window = focused()
  if not window then return end
  if window.fullscreen > 0 then
    hl.dispatch(dsp.window.fullscreen_state({ window = window, internal = 0, client = 0 }))
  end
  if window.pinned then
    hl.dispatch(dsp.window.pin({ window = window }))
    hl.dispatch(dsp.window.float({ window = window, action = "disable" }))
    return
  end
  -- 1300x900, or nine tenths of a display too small for that.
  local display = window.monitor
  local w, h = display.width / display.scale, display.height / display.scale
  if display.transform % 2 == 1 then w, h = h, w end
  hl.dispatch(dsp.window.float({ window = window, action = "enable" }))
  hl.dispatch(dsp.window.resize({ window = window, x = math.min(1300, w * 9 // 10), y = math.min(900, h * 9 // 10) }))
  hl.dispatch(dsp.window.center({ window = window }))
  hl.dispatch(dsp.window.pin({ window = window }))
  hl.dispatch(dsp.window.alter_zorder({ window = window, mode = "top" }))
end

-- The focused window <px> wider or taller (<axis> x or y); less, below 0.
-- Hyprland moves the edge a tile shares with its neighbour, which shrinks a
-- tile on the right for "wider": that step is taken back, and as much again.
local function resize_focused(axis, px)
  local window = focused()
  if not window or window.fullscreen > 0 then return end
  local function gain(by)
    local before = window.size[axis]
    hl.dispatch(dsp.window.resize({ window = window, x = axis == "x" and by or 0, y = axis == "y" and by or 0, relative = true }))
    return window.size[axis] - before
  end
  local gained = gain(px)
  if gained * px > 0 then return end
  -- One that did not move may be as far as it goes that way: if the other way
  -- is the wrong one too, back.
  if gain(gained - px) * px < 0 then gain(px) end
end

nova.section("Windows")

nova.bind("SUPER + W", "Close window", dsp.window.close(), { id = "close-window" })
nova.bind("CTRL + ALT + DELETE", "Close all windows", nova.actions.window_close_all, { id = "close-all-windows" })

nova.bind("SUPER + T", "Float or tile window", dsp.window.float({ action = "toggle" }), { id = "float-or-tile" })
nova.bind("SUPER + F", "Full screen", dsp.window.fullscreen({ mode = "fullscreen" }), { id = "full-screen" })
nova.bind("SUPER + CTRL + F", "Full screen within the tile", nova.actions.window_tiled_fullscreen_toggle, { id = "full-screen-in-tile" })
nova.bind("SUPER + ALT + F", "Full width", dsp.window.fullscreen({ mode = "maximized" }), { id = "full-width" })
nova.bind("SUPER + O", "Pop window out, floating on every workspace", nova.actions.window_pop, { id = "pop-window-out" })
nova.bind("SUPER + J", "Split the other way", dsp.layout("togglesplit"), { id = "split-other-way" })
nova.bind("SUPER + P", "Window at its own size in its tile", dsp.window.pseudo(), { id = "window-own-size" })
nova.bind("SUPER + ALT + Home", "Remember window width", "nova-hyprland-window-width save", { id = "remember-window-width" })
nova.bind("SUPER + Home", "Restore window width", "nova-hyprland-window-width restore", { id = "restore-window-width" })
-- The tag is a rule's (rules.lua).
nova.bind("SUPER + BACKSPACE", "Make window see-through or solid", dsp.window.tag({ tag = "see-through" }), { id = "see-through-or-solid" })
nova.bind("SUPER + SHIFT + BACKSPACE", "Gaps between windows on or off", "nova-hyprland-window-gaps-toggle", { id = "gaps-on-or-off" })
nova.bind("SUPER + CTRL + BACKSPACE", "Lone window square or full size", "nova-hyprland-window-single-square-aspect-toggle", { id = "lone-window-square" })

local directions = { { "LEFT", "l", "left" }, { "RIGHT", "r", "right" }, { "UP", "u", "up" }, { "DOWN", "d", "down" } }
local beside = { left = "to the left", right = "to the right", up = "above", down = "below" }
for _, each in ipairs(directions) do
  local key, direction, name = each[1], each[2], each[3]
  nova.bind("SUPER + " .. key, "Focus window " .. beside[name], dsp.focus({ direction = direction }), { id = "focus-" .. name })
end
for _, each in ipairs(directions) do
  local key, direction, name = each[1], each[2], each[3]
  nova.bind("SUPER + SHIFT + " .. key, "Swap window " .. (name == "left" and "to the left" or name == "right" and "to the right" or name),
    dsp.window.swap({ direction = direction }), { id = "swap-" .. name })
end

-- The window ALT + TAB lands on is raised too, which one behind a floating
-- window needs: two binds of the same keys, one shortcut.
nova.bind("ALT + TAB", "Next window", dsp.window.cycle_next(), { id = "next-window" })
nova.bind("ALT + SHIFT + TAB", "Previous window", dsp.window.cycle_next({ next = false }), { id = "previous-window" })
nova.bind("ALT + TAB", nil, dsp.window.bring_to_top(), { id = "next-window" })
nova.bind("ALT + SHIFT + TAB", nil, dsp.window.bring_to_top(), { id = "previous-window" })

-- Resizing with - and =: 100 px a press, 25 with ALT, 300 with CTRL.
for _, step in ipairs({ { "", 100, "" }, { "ALT + ", 25, " a little" }, { "CTRL + ", 300, " a lot" } }) do
  local mods, px, how = step[1], step[2], step[3]
  local function resize(keys, name, axis, by)
    local action = "window_" .. name .. how:gsub(" ", "_")
    nova.actions[action] = function() resize_focused(axis, by) end
    nova.bind(keys, "Make window " .. name .. how, nova.actions[action], { id = name .. how:gsub(" ", "-") })
  end
  resize("SUPER + " .. mods .. "code:20", "narrower", "x", -px)
  resize("SUPER + " .. mods .. "code:21", "wider", "x", px)
  resize("SUPER + SHIFT + " .. mods .. "code:20", "shorter", "y", -px)
  resize("SUPER + SHIFT + " .. mods .. "code:21", "taller", "y", px)
end

nova.bind("SUPER + mouse:272", "Move window", dsp.window.drag(), { id = "drag-window", mouse = true })
nova.bind("SUPER + mouse:273", "Resize window", dsp.window.resize(), { id = "drag-resize-window", mouse = true })

-- Groups: windows stacked in one tile, as tabs.
nova.bind("SUPER + G", "Group window, or undo the group", dsp.group.toggle(), { id = "group-window" })
nova.bind("SUPER + ALT + G", "Move window out of its group", dsp.window.move({ out_of_group = true }), { id = "out-of-group" })
for _, each in ipairs(directions) do
  local key, direction, name = each[1], each[2], each[3]
  nova.bind("SUPER + ALT + " .. key, "Move window into the group " .. beside[name], dsp.window.move({ into_group = direction }), { id = "into-group-" .. name })
end

nova.bind("SUPER + ALT + TAB", "Next window in group", dsp.group.next(), { id = "group-next" })
nova.bind("SUPER + ALT + SHIFT + TAB", "Previous window in group", dsp.group.prev(), { id = "group-previous" })
nova.bind("SUPER + CTRL + LEFT", "Previous window in group", dsp.group.prev(), { id = "group-previous-arrow" })
nova.bind("SUPER + CTRL + RIGHT", "Next window in group", dsp.group.next(), { id = "group-next-arrow" })
nova.bind("SUPER + ALT + mouse_down", "Next window in group", dsp.group.next(), { id = "group-next-wheel" })
nova.bind("SUPER + ALT + mouse_up", "Previous window in group", dsp.group.prev(), { id = "group-previous-wheel" })
for index = 1, 5 do
  nova.bind("SUPER + ALT + code:" .. (index + 9), "Window " .. index .. " of the group", dsp.group.active({ index = index }), { id = "group-window-" .. index })
end

nova.section("Workspaces")

local function each_workspace(mods, describe, action, id)
  for number = 1, 10 do
    nova.bind(mods .. " + code:" .. (number + 9), describe:format(number), action(tostring(number)), { id = id:format(number) })
  end
end
each_workspace("SUPER", "Switch to workspace %d", function(workspace) return dsp.focus({ workspace = workspace }) end, "workspace-%d")
each_workspace("SUPER + SHIFT", "Move window to workspace %d", function(workspace)
  return dsp.window.move({ workspace = workspace })
end, "to-workspace-%d")
each_workspace("SUPER + SHIFT + ALT", "Move window to workspace %d, staying here", function(workspace)
  return dsp.window.move({ workspace = workspace, follow = false })
end, "to-workspace-%d-staying")

nova.bind("SUPER + TAB", "Next workspace", dsp.focus({ workspace = "e+1" }), { id = "next-workspace" })
nova.bind("SUPER + SHIFT + TAB", "Previous workspace", dsp.focus({ workspace = "e-1" }), { id = "previous-workspace" })
nova.bind("SUPER + CTRL + TAB", "Back to the last workspace", dsp.focus({ workspace = "previous" }), { id = "last-workspace" })
nova.bind("SUPER + mouse_down", "Next workspace", dsp.focus({ workspace = "e+1" }), { id = "next-workspace-wheel" })
nova.bind("SUPER + mouse_up", "Previous workspace", dsp.focus({ workspace = "e-1" }), { id = "previous-workspace-wheel" })

nova.bind("SUPER + S", "Show or hide the scratchpad", dsp.workspace.toggle_special("scratchpad"), { id = "scratchpad" })
nova.bind("SUPER + ALT + S", "Move window to the scratchpad", dsp.window.move({ workspace = "special:scratchpad", follow = false }), { id = "to-scratchpad" })

nova.bind("CTRL + ALT + TAB", "Next display", dsp.focus({ monitor = "+1" }), { id = "next-display" })
nova.bind("CTRL + ALT + SHIFT + TAB", "Previous display", dsp.focus({ monitor = "-1" }), { id = "previous-display" })
local towards = { left = "on the left", right = "on the right", up = "above", down = "below" }
for _, each in ipairs(directions) do
  local key, direction, name = each[1], each[2], each[3]
  nova.bind("SUPER + SHIFT + ALT + " .. key, "Move workspace to the display " .. towards[name], dsp.workspace.move({ monitor = direction }), { id = "workspace-to-display-" .. name })
end
