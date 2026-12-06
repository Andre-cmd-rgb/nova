-- Windows, their groups, workspaces and displays.
--
-- Number keys are bound by keycode (code:10 is 1, through code:19 for 0), and
-- - and = by code:20 and code:21, so they are the same keys in every layout.

local dsp = hl.dsp

-- Four of the keys below are Lua of Hyprland's own, each the commands of its
-- nova-hyprland-window-* script, step for step: a press starts no process
-- (it started bash, jq and a hyprctl for each step: ten processes for
-- SUPER + O, seven of them hyprctl, one after another). The scripts stay,
-- for `nova hyprland window` and the logout's close-all. Like them, each
-- acts on the focused window as `hyprctl activewindow` names it (none when
-- it is not mapped), and does nothing without one. In nova.actions, so that
-- SUPER + K can run them too.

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
  if window and window.mapped then return window end
end

-- The window told it is fullscreen (client state 2) while Hyprland keeps it
-- in its tile (internal state 0), so a video or a game fills only that tile;
-- or told it is not, when it was.
function nova.actions.window_tiled_fullscreen_toggle()
  local window = focused()
  local told = window and window.fullscreen_client or 0
  hl.dispatch(dsp.window.fullscreen_state({ internal = 0, client = told == 2 and 0 or 2 }))
end

-- The focused window floated at 1300x900 in the middle of its display,
-- pinned on every workspace, on top and tagged pop; or, the one popped
-- (pinned), back into the tiling, untagged. A step Hyprland refuses with an
-- error ends it there, as it ended the script; one it only warns about (a
-- window it will not pin) does not.
function nova.actions.window_pop()
  local window = focused()
  if not window then return end
  local steps
  if window.pinned then
    steps = {
      dsp.window.pin({ window = window }),
      dsp.window.float({ window = window, action = "toggle" }),
      dsp.window.tag({ window = window, tag = "-pop" }),
    }
  else
    steps = {
      dsp.window.float({ window = window, action = "toggle" }),
      dsp.window.resize({ window = window, x = 1300, y = 900 }),
      dsp.window.center({ window = window }),
      dsp.window.pin({ window = window }),
      dsp.window.alter_zorder({ window = window, mode = "top" }),
      dsp.window.tag({ window = window, tag = "+pop" }),
    }
  end
  for _, step in ipairs(steps) do
    local result = hl.dispatch(step)
    if type(result) == "table" and result.ok == false and result.level == "error" then return end
  end
end

-- The focused window drawn opaque, or see-through as before.
function nova.actions.window_transparency_toggle()
  local window = focused()
  if not window then return end
  hl.dispatch(dsp.window.set_prop({ window = window, prop = "opaque", value = "toggle" }))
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
nova.bind("SUPER + BACKSPACE", "Make window see-through or solid", nova.actions.window_transparency_toggle, { id = "see-through-or-solid" })
nova.bind("SUPER + SHIFT + BACKSPACE", "Gaps between windows on or off", "nova-hyprland-window-gaps-toggle", { id = "gaps-on-or-off" })
nova.bind("SUPER + CTRL + BACKSPACE", "Lone window square or full size", "nova-hyprland-window-single-square-aspect-toggle", { id = "lone-window-square" })

nova.bind("SUPER + LEFT", "Focus window to the left", dsp.focus({ direction = "l" }), { id = "focus-left" })
nova.bind("SUPER + RIGHT", "Focus window to the right", dsp.focus({ direction = "r" }), { id = "focus-right" })
nova.bind("SUPER + UP", "Focus window above", dsp.focus({ direction = "u" }), { id = "focus-up" })
nova.bind("SUPER + DOWN", "Focus window below", dsp.focus({ direction = "d" }), { id = "focus-down" })

nova.bind("SUPER + SHIFT + LEFT", "Swap window to the left", dsp.window.swap({ direction = "l" }), { id = "swap-left" })
nova.bind("SUPER + SHIFT + RIGHT", "Swap window to the right", dsp.window.swap({ direction = "r" }), { id = "swap-right" })
nova.bind("SUPER + SHIFT + UP", "Swap window up", dsp.window.swap({ direction = "u" }), { id = "swap-up" })
nova.bind("SUPER + SHIFT + DOWN", "Swap window down", dsp.window.swap({ direction = "d" }), { id = "swap-down" })

-- ALT + TAB cycles the windows and raises the one it lands on, which a
-- floating window behind another needs: two binds of the same keys, one
-- shortcut.
nova.bind("ALT + TAB", "Next window", dsp.window.cycle_next(), { id = "next-window" })
nova.bind("ALT + SHIFT + TAB", "Previous window", dsp.window.cycle_next({ next = false }), { id = "previous-window" })
nova.bind("ALT + TAB", nil, dsp.window.bring_to_top(), { id = "next-window" })
nova.bind("ALT + SHIFT + TAB", nil, dsp.window.bring_to_top(), { id = "previous-window" })

-- Resizing with - and =: 100 px a press, 25 with ALT, 300 with CTRL.
for _, step in ipairs({ { "", 100, "", "" }, { "ALT + ", 25, " a little", "-a-little" }, { "CTRL + ", 300, " a lot", "-a-lot" } }) do
  local mods, px, how, named = step[1], step[2], step[3], step[4]
  local function resize(x, y) return dsp.window.resize({ x = x, y = y, relative = true }) end
  nova.bind("SUPER + " .. mods .. "code:20", "Make window narrower" .. how, resize(-px, 0), { id = "narrower" .. named })
  nova.bind("SUPER + " .. mods .. "code:21", "Make window wider" .. how, resize(px, 0), { id = "wider" .. named })
  nova.bind("SUPER + SHIFT + " .. mods .. "code:20", "Make window shorter" .. how, resize(0, -px), { id = "shorter" .. named })
  nova.bind("SUPER + SHIFT + " .. mods .. "code:21", "Make window taller" .. how, resize(0, px), { id = "taller" .. named })
end

nova.bind("SUPER + mouse:272", "Move window", dsp.window.drag(), { id = "drag-window", mouse = true })
nova.bind("SUPER + mouse:273", "Resize window", dsp.window.resize(), { id = "drag-resize-window", mouse = true })

-- Groups: windows stacked in one tile, as tabs.
nova.bind("SUPER + G", "Group window, or undo the group", dsp.group.toggle(), { id = "group-window" })
nova.bind("SUPER + ALT + G", "Move window out of its group", dsp.window.move({ out_of_group = true }), { id = "out-of-group" })

nova.bind("SUPER + ALT + LEFT", "Move window into the group to the left", dsp.window.move({ into_group = "l" }), { id = "into-group-left" })
nova.bind("SUPER + ALT + RIGHT", "Move window into the group to the right", dsp.window.move({ into_group = "r" }), { id = "into-group-right" })
nova.bind("SUPER + ALT + UP", "Move window into the group above", dsp.window.move({ into_group = "u" }), { id = "into-group-up" })
nova.bind("SUPER + ALT + DOWN", "Move window into the group below", dsp.window.move({ into_group = "d" }), { id = "into-group-down" })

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

for number = 1, 10 do
  local key = "code:" .. (number + 9)
  local workspace = tostring(number)
  nova.bind("SUPER + " .. key, "Switch to workspace " .. number, dsp.focus({ workspace = workspace }), { id = "workspace-" .. number })
end
for number = 1, 10 do
  local key = "code:" .. (number + 9)
  local workspace = tostring(number)
  nova.bind("SUPER + SHIFT + " .. key, "Move window to workspace " .. number, dsp.window.move({ workspace = workspace }), { id = "to-workspace-" .. number })
end
for number = 1, 10 do
  local key = "code:" .. (number + 9)
  local workspace = tostring(number)
  nova.bind(
    "SUPER + SHIFT + ALT + " .. key,
    "Move window to workspace " .. number .. ", staying here",
    dsp.window.move({ workspace = workspace, follow = false }),
    { id = "to-workspace-" .. number .. "-staying" }
  )
end

nova.bind("SUPER + TAB", "Next workspace", dsp.focus({ workspace = "e+1" }), { id = "next-workspace" })
nova.bind("SUPER + SHIFT + TAB", "Previous workspace", dsp.focus({ workspace = "e-1" }), { id = "previous-workspace" })
nova.bind("SUPER + CTRL + TAB", "Back to the last workspace", dsp.focus({ workspace = "previous" }), { id = "last-workspace" })
nova.bind("SUPER + mouse_down", "Next workspace", dsp.focus({ workspace = "e+1" }), { id = "next-workspace-wheel" })
nova.bind("SUPER + mouse_up", "Previous workspace", dsp.focus({ workspace = "e-1" }), { id = "previous-workspace-wheel" })

nova.bind("SUPER + S", "Show or hide the scratchpad", dsp.workspace.toggle_special("scratchpad"), { id = "scratchpad" })
nova.bind("SUPER + ALT + S", "Move window to the scratchpad", dsp.window.move({ workspace = "special:scratchpad", follow = false }), { id = "to-scratchpad" })

nova.bind("CTRL + ALT + TAB", "Next display", dsp.focus({ monitor = "+1" }), { id = "next-display" })
nova.bind("CTRL + ALT + SHIFT + TAB", "Previous display", dsp.focus({ monitor = "-1" }), { id = "previous-display" })
nova.bind("SUPER + SHIFT + ALT + LEFT", "Move workspace to the display on the left", dsp.workspace.move({ monitor = "l" }), { id = "workspace-to-display-left" })
nova.bind("SUPER + SHIFT + ALT + RIGHT", "Move workspace to the display on the right", dsp.workspace.move({ monitor = "r" }), { id = "workspace-to-display-right" })
nova.bind("SUPER + SHIFT + ALT + UP", "Move workspace to the display above", dsp.workspace.move({ monitor = "u" }), { id = "workspace-to-display-up" })
nova.bind("SUPER + SHIFT + ALT + DOWN", "Move workspace to the display below", dsp.workspace.move({ monitor = "d" }), { id = "workspace-to-display-down" })
