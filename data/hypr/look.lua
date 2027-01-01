-- How windows look and move: gaps, borders, corners, shadows and animations.
-- The theme sets the colours after this (theme/templates/hyprland.lua.tpl).
-- https://wiki.hypr.land/Configuring/Basics/Variables/

local border = { colors = { "rgba(33ccffee)", "rgba(00ff99ee)" }, angle = 45 }
local inactive_border = "rgba(595959aa)"

hl.config({
  -- 8 between windows and 8 at the screen's edge, on the 4 px grid.
  general = {
    gaps_in = 4,
    gaps_out = 8,
    border_size = 2,
    col = { active_border = border, inactive_border = inactive_border },
  },

  decoration = {
    -- The shell's panels and menus take theirs from this one.
    rounding = 8,
    -- Floating windows stand above the tiles on a soft shadow; the tiles have
    -- none (rules.lua), so the desktop costs nothing for it.
    shadow = { range = 24, render_power = 3, color = "rgba(00000066)", offset = { 0, 4 } },
    -- Behind terminals alone (rules.lua). Hyprland blurs the background once
    -- for the tiled ones, and keeps it.
    blur = { size = 8, passes = 3 },
    dim_special = 0.3,
  },

  -- A group's tabs. The title of the window in view is bold.
  group = {
    col = { border_active = border, border_inactive = inactive_border },
    groupbar = {
      height = 24,
      font_size = 12,
      font_family = "monospace",
      font_weight_active = "ultraheavy",
      indicator_height = 1,
      indicator_gap = 4,
      gaps_in = 4,
      gaps_out = 0,
      gradients = true,
      gradient_rounding = 8,
      gradient_round_only_edges = false,
    },
  },
})

-- ---------------------------------------------------------------- motion
-- Things come in about 200 ms and leave in 130, and nothing bounces.
-- https://wiki.hypr.land/Configuring/Advanced-and-Cool/Animations/

-- What changes place moves on a spring, which starts from rest and can be sent
-- elsewhere on its way. Damping just under critical, twice the stiffness's
-- square root: it stops without passing its place, and without a slow creep.
hl.curve("settle", { type = "spring", mass = 1, stiffness = 484, damping = 42 })
-- The same, slower, for a whole workspace's way across the screen.
hl.curve("glide", { type = "spring", mass = 1, stiffness = 289, damping = 32.5 })
-- What only appears or changes colour.
hl.curve("ease", { type = "bezier", points = { { 0.25, 1 }, { 0.5, 1 } } })

-- The last word on how workspaces move, yours included, for `at_once` below.
local workspaces
local animation = hl.animation
hl.animation = function(spec)
  if spec.leaf == "workspaces" then workspaces = spec end
  return animation(spec)
end

-- Speeds are in tenths of a second; a spring has its own, but must name one.
local function animate(leaf, speed, curve, style)
  local kind = (curve == "settle" or curve == "glide") and "spring" or "bezier"
  hl.animation({ leaf = leaf, enabled = true, speed = speed, [kind] = curve, style = style })
end

animate("global", 2, "ease")
animate("windows", 1, "settle")
animate("windowsIn", 1, "settle", "popin 90%")
animate("windowsOut", 1.3, "ease", "popin 95%")
animate("fadeIn", 1.5, "ease")
animate("fadeOut", 1.3, "linear")
-- The focus is where the key sent it at once.
hl.animation({ leaf = "fadeSwitch", enabled = false })
animate("border", 1.3, "ease")
animate("layersIn", 2, "ease", "fade")
animate("layersOut", 1.3, "ease", "fade")
animate("fadeLayersIn", 1.5, "ease")
animate("fadeLayersOut", 1.3, "linear")
animate("workspaces", 1, "glide", "slide")
animate("specialWorkspaceIn", 1, "settle", "slidefadevert 10%")
animate("specialWorkspaceOut", 1.3, "ease", "slidefadevert 10%")

-- A workspace slides after a swipe and for a click, which show where it is.
-- With Super held it is there at once: whoever presses a key knows where they
-- are going. Hyprland reads whether to animate at the next frame.
local presses = 0
hl.on("workspace.active", function()
  if workspaces.enabled == false or not (hl.is_key_down("Super_L") or hl.is_key_down("Super_R")) then return end
  presses = presses + 1
  local this = presses
  animation({ leaf = "workspaces", enabled = false })
  hl.timer(function()
    if this == presses then animation(workspaces) end
  end, { timeout = 80, type = "oneshot" })
end)

-- foot empties its window before it closes it, so what would fade is a frame
-- round nothing: its windows go at once, and the others glide into the place.
hl.on("window.close", function(window)
  local class = tostring(window.class)
  if class:match("foot$") or class:match("^org%.nova%.") or class:match("^TUI%.") then
    hl.dispatch(hl.dsp.window.set_prop({ window = window, prop = "no_anim", value = "1" }))
  end
end)
