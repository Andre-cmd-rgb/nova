-- Window borders in the theme's colours: the accent round the focused window
-- and the focused group, a quiet shade round the rest. A palette may give its own
-- hyprland_active_border or hyprland_inactive_border, a colour or a
-- gradient ("rgb(...) rgb(...) 45deg").
local focused = {{ hypr_gradient hyprland_active_border accent }}
local unfocused = {{ hypr_gradient hyprland_inactive_border dark_foreground }}

hl.config({
  general = { col = { active_border = focused, inactive_border = unfocused } },
  group = { col = { border_active = focused, border_inactive = unfocused } },
})

-- The shadow under what floats (default/hypr/look.lua): on a light theme's
-- desktop all of it would be a dirty edge.
hl.config({ decoration = { shadow = { color = "{{ mode }}" == "dark" and "rgba(00000066)" or "rgba(0000002e)" } } })

-- A group's tab bar sits over the wallpaper, so its tabs are the theme's
-- background, nearly solid, under the theme's text: quieter for the windows
-- not in view, and read on the brightest wallpaper all the same.
hl.config({
  group = {
    groupbar = {
      text_color = "rgb({{ foreground_strip }})",
      text_color_inactive = "rgb({{ legible_strip muted background 5.3 }})",
      col = { active = "rgba({{ background_strip }}f2)", inactive = "rgba({{ background_strip }}f2)" },
    },
  },
})
