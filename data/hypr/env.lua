-- The environment of everything the session starts.

hl.env("XCURSOR_SIZE", "24")
hl.env("HYPRCURSOR_SIZE", "24")
-- Nova's cursor theme, or the one you chose.
require("default.hypr.cursor")

-- Wayland for every toolkit that can draw on it, X11 for the rest. Not
-- GTK_USE_PORTAL: the shell would wait for the portal before it can lock the
-- screen, so nova-launch gives it to apps alone.
hl.env("GDK_BACKEND", "wayland,x11,*")
hl.env("QT_QPA_PLATFORM", "wayland;xcb")
hl.env("QT_QPA_PLATFORMTHEME", "gtk3")
hl.env("MOZ_ENABLE_WAYLAND", "1")
hl.env("ELECTRON_OZONE_PLATFORM_HINT", "wayland")
hl.env("OZONE_PLATFORM", "wayland")
hl.env("XDG_SESSION_TYPE", "wayland")

-- The desktop portals pick Hyprland's, which shares the screen, by these.
hl.env("XDG_CURRENT_DESKTOP", "Nova:Hyprland")
hl.env("XDG_SESSION_DESKTOP", "Nova")
-- xdg-utils knows no Hyprland, and would ask the X server which desktop this
-- is, starting XWayland for every link opened. "generic" is what it ends on.
hl.env("DE", "generic")

hl.env("NOVA_PATH", nova.path)

-- Nova's commands first on the PATH, and there once.
local bin = nova.lib .. "/bin"
local path = { bin }
for entry in (os.getenv("PATH") or "/usr/local/bin:/usr/bin"):gmatch("[^:]+") do
  if entry ~= bin then path[#path + 1] = entry end
end
hl.env("PATH", table.concat(path, ":"))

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
