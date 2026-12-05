-- How windows, workspaces and the cursor behave.
-- https://wiki.hypr.land/Configuring/Basics/Variables/

hl.config({
  -- Windows tile one way, Hyprland's dwindle (its default), or float. A new
  -- window splits the focused one on its right or below, and a split stays
  -- the way it was made when its windows change.
  dwindle = { preserve_split = true, force_split = 2 },

  misc = {
    disable_hyprland_logo = true,
    disable_splash_rendering = true,
    -- What shows where nothing is drawn: before the shell's first frame at
    -- boot, and behind the desktop while its picture loads. Black, as the
    -- boot before it and the greeter's (greeter-hyprland.lua), not
    -- Hyprland's dark grey, which reads as a frame of its own.
    background_color = "rgb(000000)",
    disable_scale_notification = true,
    -- A window that asks for focus (a link opened in the browser) gets it.
    focus_on_activate = true,
    -- A window is "not responding" after three missed pings, not five.
    anr_missed_pings = 3,
    -- A window that asks for focus while another is fullscreen takes its place.
    on_focus_under_fullscreen = 1,
    -- A window opens on the workspace in view, not the one its program
    -- started from.
    initial_workspace_tracking = 0,
    -- A shell restarted after its lock screen died takes the lock back
    -- (nova-restart-shell), rather than leaving the session unlocked.
    allow_session_lock_restore = true,
    -- Variable refresh (FreeSync, Adaptive-Sync), on a display that has it,
    -- for a fullscreen window that says it shows a game or a video
    -- (Wayland's content type): its frames come as it draws them, without
    -- tearing or stutter. Not for every fullscreen window, nor the desktop:
    -- some displays flicker as the rate changes, most where little moves.
    vrr = 3,
  },

  cursor = {
    hide_on_key_press = true,
    warp_on_change_workspace = 1,
  },

  binds = { hide_special_on_workspace_change = true },

  -- Hyprland switches a display to HDR when a fullscreen window asks for it
  -- (an HDR video on YouTube, say), but HDR needs the display at 10 bits per
  -- channel and Nova runs every display at 8: the ThinkPad P1's panel keeps
  -- its framebuffer compression only at 8. The switch then only warned, "wide
  -- color gamut is enabled but the display is not in 10-bit mode", over the
  -- video. Off, the video plays tone-mapped to the display, as in a window.
  render = { cm_auto_hdr = 0 },

  -- Hyprland's log ($XDG_RUNTIME_DIR/hypr/*/hyprland.log) has the time on
  -- each line. Its own lines stay off, as by default; the log then has
  -- aquamarine's: how the displays, the graphics card and the input devices
  -- came up, and after the first frame input devices and displays added and
  -- removed, udev, modesets and the session, but no line for each input
  -- event or cursor buffer (packaging/hyprland/aquamarine-event-lines.patch),
  -- so a slow start, a dock or a wake can be read in it.
  debug = { disable_time = false },
})
