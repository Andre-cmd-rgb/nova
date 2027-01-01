-- What the session starts, in order, once Hyprland is up.

-- X11 programs scale themselves (env.lua), most by what
-- nova-hyprland-x11-scale tells the X server. Java reads only its
-- environment, a whole number: the built-in panel's scale, else the largest.
-- A J2D_UISCALE or GDK_SCALE of yours wins.
local function java_scale()
  if (os.getenv("GDK_SCALE") or "") ~= "" or (os.getenv("J2D_UISCALE") or "") ~= "" then return end
  local scale = tonumber((os.getenv("NOVA_X11_SCALE") or ""):match("^[1-9]$"))
  if not scale then
    local panel, largest = nil, 1
    for _, monitor in ipairs(hl.get_monitors()) do
      if monitor.enabled ~= false then
        if nova.internal(monitor.name) then panel = monitor.scale end
        largest = math.max(largest, monitor.scale)
      end
    end
    scale = math.floor((panel or largest) + 0.5)
  end
  if scale >= 2 then hl.env("J2D_UISCALE", tostring(scale)) end
end

hl.on("hyprland.start", function()
  -- First, so that all that follows has it; failing must not cost the shell.
  pcall(java_scale)

  -- What systemd and D-Bus start (every app, through nova-launch) gets the
  -- session's environment.
  hl.exec_cmd("systemctl --user import-environment $(env | cut -d'=' -f 1)")
  hl.exec_cmd("dbus-update-activation-environment --systemd --all")

  -- Nova's units hang from this target alone: no other desktop starts them.
  hl.exec_cmd("systemctl --user start --no-block nova-session.target")

  -- The theme again if an update changed what it is made from, so that the
  -- shell starts in it; never for long, as a hook of yours may hang.
  hl.exec_cmd("timeout -k 2 15 nova-theme refresh; exec nova-launch-shell")
  hl.exec_cmd("nova-caffeine reconcile")
  hl.exec_cmd("sleep 2 && nova-hook post-boot")
end)
