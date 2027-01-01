-- Hyprland for the login screen, started by nova-greeter-session as the user
-- `greeter`: it runs Quickshell on every display and nothing else. No keys, no
-- motion, no X11.

-- First of all: a setting below that a newer Hyprland no longer knows then
-- costs a detail, not the login screen.
hl.on("hyprland.start", function()
  hl.exec_cmd("/usr/lib/nova/bin/nova-greeter-session --client")
end)

-- Nova's cursor theme (theme/cursor), named, as Hyprcursor left to itself takes
-- whichever theme it finds first.
hl.env("XCURSOR_THEME", "Nova")
hl.env("HYPRCURSOR_THEME", "Nova")
hl.env("XCURSOR_SIZE", "24")
hl.env("HYPRCURSOR_SIZE", "24")

hl.monitor({
  output = "",
  mode = "preferred",
  position = "auto",
  scale = "auto",
})
-- At the scale and the rate the session gives it: neither the size of things
-- nor the display's mode changes as one logs in. Without that the login screen
-- still starts.
pcall(function()
  package.path = "/usr/share/nova/?.lua;" .. package.path
  local displays = require("default.hypr.displays")
  -- What was chosen in Settings (nova-greeter-session), read as words, never run.
  pcall(function()
    for line in io.lines(os.getenv("XDG_RUNTIME_DIR") .. "/nova-greeter/displays") do
      local mode, scale, turn, output = line:match("^(%S+)\t([%d.]+)\t(%d)\t(.+)$")
      if output then hl.monitor({ output = output, mode = mode, scale = tonumber(scale), transform = tonumber(turn) }) end
    end
  end)
  displays.settle()
end)
-- A display unplugged takes the keys with it, and Hyprland gives them to the
-- password's field on another only as the pointer moves: so it does, on the spot.
hl.on("monitor.removed", function()
  hl.timer(function() hl.dispatch(hl.dsp.cursor.move(hl.get_cursor_pos())) end, { timeout = 200, type = "oneshot" })
end)

hl.config({
  general = {
    gaps_in = 0,
    gaps_out = 0,
    border_size = 0,
  },
  -- The login screen's corners follow this, as the lock's follow the session's.
  decoration = {
    rounding = 8,
    shadow = { enabled = false },
    blur = { enabled = false },
  },
  animations = { enabled = false },
  input = { numlock_by_default = true },
  -- Not alone on an empty screen: the login screen brings it (Greeter.qml).
  cursor = { invisible = true },
  misc = {
    disable_hyprland_logo = true,
    disable_splash_rendering = true,
    force_default_wallpaper = 0,
    background_color = "rgb(" .. (os.getenv("NOVA_GREETER_GROUND") or "#000000"):sub(2) .. ")",
    -- Hyprland's own notices would lie over the login screen: that nothing
    -- restarts it (nova-greeter-session does), and what a desktop would want.
    disable_watchdog_warning = true,
    disable_xdg_env_checks = true,
    disable_hyprland_guiutils_check = true,
    -- The displays go dark after a while (plugins/greeter/Greeter.qml).
    key_press_enables_dpms = true,
    mouse_move_enables_dpms = true,
  },
  xwayland = { enabled = false },
  ecosystem = {
    no_update_news = true,
    no_donation_nag = true,
  },
})

-- The computer's keyboard layouts, as the session has them, so the password is
-- typed on the same keys; who set others in Settings has those (Layouts.qml).
-- Without them the login screen still starts.
local ok, keyboard = pcall(function()
  return dofile("/usr/share/nova/default/hypr/keyboard.lua").layout()
end)
if ok then
  hl.env("NOVA_GREETER_LAYOUTS", keyboard.layout)
  hl.env("NOVA_GREETER_VARIANTS", keyboard.variant)
  hl.env("NOVA_GREETER_OPTIONS", keyboard.options)
  hl.config({
    input = {
      kb_layout = keyboard.layout,
      kb_variant = keyboard.variant,
      kb_options = keyboard.options,
    },
  })
end
