-- What Hyprland adds to the session's environment (/usr/share/uwsm/env-nova),
-- for all that it starts.

hl.env("XCURSOR_SIZE", "24")
hl.env("HYPRCURSOR_SIZE", "24")
-- Nova's cursor theme, or the one you chose.
require("default.hypr.cursor")

-- Video decoding and GLX go to NVIDIA only where its card drives the display:
-- on a laptop with two, Chromium would show black video.
local function first_line(file)
  file = io.open(file)
  if not file then return nil end
  local line = file:read("l")
  file:close()
  return line or ""
end

-- The card the firmware drew its boot screen on, else the first.
local drm = os.getenv("NOVA_DRM") or "/sys/class/drm"
local vendor
for card = 0, 7 do
  local device = drm .. "/card" .. card .. "/device/"
  local boots = first_line(device .. "boot_vga") == "1"
  if boots or not vendor then vendor = first_line(device .. "vendor") or vendor end
  if boots then break end
end
if vendor == "0x10de" then
  hl.env("__GLX_VENDOR_LIBRARY_NAME", "nvidia")
  -- Named where its driver is not installed, no video is decoded on any card.
  if first_line("/usr/lib/dri/nvidia_drv_video.so") then hl.env("LIBVA_DRIVER_NAME", "nvidia") end
end

hl.config({
  -- X11 programs draw at the display's resolution and scale themselves,
  -- rather than being stretched blurry.
  xwayland = { force_zero_scaling = true },
  ecosystem = { no_update_news = true, no_donation_nag = true },
})
