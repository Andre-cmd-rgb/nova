-- Menus, panels, notifications, switches, the display, the lock, and the lid.

-- The shell's own, as global shortcuts (src/shell/services/ShellKeys.qml): a
-- press starts no process. They do nothing while there is no shell.
local function shell(name) return hl.dsp.global("nova:" .. name) end

nova.section("System")

nova.bind("SUPER + SPACE", "Nova menu", shell("menu-root"), { id = "nova-menu", field = "nova-menu" })
-- The star a ThinkPad has on F12.
nova.bind("XF86Favorites", "Nova menu", shell("menu-root"), { id = "star-key", field = "nova-menu" })
-- The Copilot key: the same menu, so it is listed nowhere.
nova.bind("SUPER + SHIFT + code:201", nil, shell("menu-root"), { field = "nova-menu" })
nova.bind("SUPER + ALT + SPACE", "Apps menu", shell("menu-apps"), { id = "apps-menu", field = "nova-menu" })
nova.bind("SUPER + ESCAPE", "System menu", shell("menu-system"), { id = "system-menu", field = "nova-menu" })
nova.bind("CTRL + ALT + DELETE", "System menu", shell("menu-system"), { id = "ctrl-alt-delete", field = "nova-menu" })
nova.bind("SUPER + CTRL + O", "Toggle menu", shell("menu-toggle"), { id = "toggle-menu", field = "nova-menu" })
nova.bind("SUPER + K", "Search keyboard shortcuts", "nova-menu-keybindings", { id = "search-shortcuts", field = "nova-menu" })
nova.bind("SUPER + CTRL + E", "Emoji", shell("panel-emojis"), { id = "emoji", field = "nova-emojis" })
nova.bind("SUPER + CTRL + SPACE", "Background picker", shell("menu-background"), { id = "background-picker", field = "nova-image-picker" })
nova.bind("SUPER + SHIFT + CTRL + SPACE", "Theme picker", shell("menu-theme"), { id = "theme-picker", field = "nova-image-picker" })
nova.bind("SUPER + SHIFT + SPACE", "Show or hide the bar", "nova-toggle-bar", { id = "bar" })
nova.bind("SUPER + B", "Go to the bar", shell("bar-keys"), { id = "bar-keys", field = "nova-keyboard-panel" })

nova.bind("SUPER + comma", "Dismiss last notification", shell("notification-dismiss"), { id = "dismiss-notification" })
nova.bind("SUPER + SHIFT + comma", "Dismiss all notifications", shell("notification-dismiss-all"), { id = "dismiss-all-notifications" })
nova.bind("SUPER + ALT + comma", "Open last notification", shell("notification-open"), { id = "open-notification" })
nova.bind("XF86NotificationCenter", "Notifications", shell("notification-history"), { id = "notification-key", field = "nova-keyboard-panel" })
nova.bind("SUPER + SHIFT + ALT + comma", "Notifications", shell("notification-history"), { id = "notification-history", field = "nova-keyboard-panel" })
nova.bind("SUPER + CTRL + comma", "Do Not Disturb on or off", "nova-toggle-notification-silencing", { id = "do-not-disturb" })

nova.bind("SUPER + CTRL + A", "Sound panel", shell("panel-audio"), { id = "sound-panel", field = "nova-keyboard-panel" })
nova.bind("SUPER + CTRL + B", "Bluetooth panel", shell("panel-bluetooth"), { id = "bluetooth-panel", field = "nova-keyboard-panel" })
nova.bind("SUPER + CTRL + W", "Network panel", shell("panel-network"), { id = "network-panel", field = "nova-keyboard-panel" })
nova.bind("SUPER + CTRL + P", "Power panel", shell("panel-power"), { id = "power-panel", field = "nova-keyboard-panel" })
nova.bind("SUPER + CTRL + D", "Display panel", shell("panel-monitor"), { id = "display-panel", field = "nova-keyboard-panel" })
nova.bind("XF86Display", "Display panel", shell("panel-monitor"), { id = "display-key", field = "nova-keyboard-panel" })
-- The bar clock's month card, or the Calendar where the bar has no clock.
nova.bind("SUPER + CTRL + ALT + D", "Calendar", "nova-calendar card", { id = "calendar", field = "nova-keyboard-panel" })
nova.bind("SUPER + CTRL + ALT + W", "Weather", shell("panel-weather"), { id = "weather", field = "nova-keyboard-panel" })

-- The bar's panels by place: 1 is the leftmost of the icons on the right.
for panel = 1, 9 do
  nova.bind("SUPER + CTRL + code:" .. (panel + 9), "Panel " .. panel .. " on the bar's right", shell("panel-right-" .. panel), { id = "bar-panel-" .. panel, field = "nova-keyboard-panel" })
end

nova.bind("SUPER + CTRL + ALT + T", "Show the time", "nova-notification-time", { id = "show-time" })
nova.bind("SUPER + CTRL + ALT + B", "Show the battery left", "nova-notification-battery", { id = "show-battery" })

nova.bind("SUPER + CTRL + I", "Caffeine on or off", "nova-caffeine toggle", { id = "caffeine" })
nova.bind("SUPER + CTRL + N", "Night light on or off", "nova-toggle-nightlight", { id = "night-light" })
nova.bind("SUPER + CTRL + Delete", "Laptop display on or off", "nova-hyprland-monitor-internal toggle", { id = "laptop-display" })
nova.bind("SUPER + CTRL + ALT + Delete", "Mirror the laptop display, or stop", "nova-hyprland-monitor-internal-mirror toggle", { id = "mirror-laptop-display" })
-- The key right of the full stop, whatever the layout has there.
nova.bind("SUPER + code:61", "Scale display up", "nova-hyprland-monitor-scaling up", { id = "scale-up" })
nova.bind("SUPER + ALT + code:61", "Scale display down", "nova-hyprland-monitor-scaling down", { id = "scale-down" })

nova.bind("SUPER + CTRL + Z", "Zoom in", function()
  local zoom = hl.get_config("cursor.zoom_factor") or 1
  -- Hyprland takes 10 at most, and shows an error for more.
  hl.config({ cursor = { zoom_factor = math.min(zoom + 1, 10) } })
end, { id = "zoom-in" })
nova.bind("SUPER + CTRL + ALT + Z", "Zoom back to normal", function()
  hl.config({ cursor = { zoom_factor = 1 } })
end, { id = "zoom-reset" })

nova.bind("SUPER + CTRL + L", "Lock screen", "nova-system-lock", { id = "lock-screen" })

-- What Settings says it does; behind the lock, nothing but the sleep.
nova.bind("XF86PowerOff", "Power button", "nova-power-button press", { id = "power-button", locked = true })
