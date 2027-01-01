-- How windows, workspaces and the cursor behave. Only what differs from
-- Hyprland's own defaults.
-- https://wiki.hypr.land/Configuring/Basics/Variables/

hl.config({
  -- A new window splits the focused one on its right or below, and a split
  -- stays the way it was made when its windows change.
  dwindle = { preserve_split = true, force_split = 2 },

  misc = {
    disable_hyprland_logo = true,
    disable_splash_rendering = true,
    -- Before the shell's first frame, and behind the desktop's picture as it
    -- loads: black, as the boot before it.
    background_color = "rgb(000000)",
    disable_scale_notification = true,
    -- Nova starts Hyprland by its own name, through uwsm: neither is a mistake
    -- to warn about.
    disable_xdg_env_checks = true,
    disable_watchdog_warning = true,
    -- nova-hyprland-config.path reloads instead, once pacman is done: by
    -- itself Hyprland would load a config half replaced.
    disable_autoreload = true,
    -- A window that asks for focus (a link opened in the browser) gets it, and
    -- takes the place of a full-screen one.
    focus_on_activate = true,
    on_focus_under_fullscreen = 1,
    -- Every app with a window would be woken to answer a ping every 1.5 s, on
    -- battery too, to be called "not responding" sooner.
    enable_anr_dialog = false,
    -- A window opens on the workspace in view, not the one its program
    -- started from.
    initial_workspace_tracking = 0,
    -- A shell restarted after its lock screen died takes the lock back.
    allow_session_lock_restore = true,
    -- Variable refresh for a full-screen game or video only: as the rate
    -- changes, some displays flicker where little moves.
    vrr = 3,
  },

  cursor = {
    hide_on_key_press = true,
    warp_on_change_workspace = 1,
  },

  binds = { hide_special_on_workspace_change = true },

  render = {
    -- HDR needs 10 bits a channel, and Nova runs displays at 8: HDR video
    -- plays tone-mapped, as in a window.
    cm_auto_hdr = 0,
  },

  -- The time on each line of Hyprland's log.
  debug = { disable_time = false },
})
