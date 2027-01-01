-- What the session starts, in order, once Hyprland is up.

-- X11 programs scale themselves (env.lua), most by what
-- nova-hyprland-x11-scale tells the X server. Java reads only its
-- environment, a whole number: the built-in panel's scale, else the largest.
-- A J2D_UISCALE or GDK_SCALE of yours wins.
local function java_scale()
  if (os.getenv("GDK_SCALE") or "") ~= "" or (os.getenv("J2D_UISCALE") or "") ~= "" then return end
  local panel, largest = nil, 1
  for _, monitor in ipairs(hl.get_monitors()) do
    if monitor.enabled ~= false then
      if nova.internal(monitor.name) then panel = monitor.scale end
      largest = math.max(largest, monitor.scale)
    end
  end
  local scale = math.floor((panel or largest) + 0.5)
  if scale >= 2 then hl.env("J2D_UISCALE", tostring(scale)) end
end

hl.on("hyprland.start", function()
  -- First, so that all that follows has it; failing must not cost the shell.
  pcall(java_scale)

  -- The environment goes to what systemd and D-Bus start, and Nova's units
  -- after it; at logout all of it is taken back.
  hl.exec_cmd("nova-session-ready")

  -- The theme again if an update changed what it is made from, so that the
  -- shell starts in it; never for long, as a hook of yours may hang.
  hl.exec_cmd("timeout -k 2 15 nova-theme refresh; exec nova-launch-shell")
  hl.exec_cmd("sleep 2 && nova-hook post-boot")
  -- An app installed since the last login takes the theme, and every app one
  -- set in another desktop. Not at once: its hundred small programs would have
  -- the processor the bar needs to come up.
  hl.exec_cmd("sleep 2 && nova-theme-apply")
end)
