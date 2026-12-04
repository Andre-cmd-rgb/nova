-- Menus, panels, notifications, switches, the display, the lock, and the lid.

nova.section("System")

nova.bind("SUPER + SPACE", "Nova menu", "nova-menu toggle", { id = "nova-menu" })
-- The Copilot key sends SUPER + SHIFT + F23 (code:201). It is the same menu
-- as SUPER + SPACE, so it is listed nowhere: no description.
nova.bind("SUPER + SHIFT + code:201", nil, "nova-menu toggle root")
nova.bind("SUPER + ALT + SPACE", "Apps menu", "nova-menu toggle apps", { id = "apps-menu" })
nova.bind("SUPER + ESCAPE", "System menu", "nova-menu toggle system", { id = "system-menu" })
nova.bind("SUPER + CTRL + O", "Toggle menu", "nova-menu toggle toggle", { id = "toggle-menu" })
nova.bind("SUPER + K", "Search keyboard shortcuts", "nova-menu-keybindings", { id = "search-shortcuts" })
nova.bind("SUPER + CTRL + E", "Emoji", "nova-shell shell toggle nova.emojis", { id = "emoji" })
nova.bind("SUPER + CTRL + SPACE", "Background picker", "nova-menu toggle background", { id = "background-picker" })
nova.bind("SUPER + SHIFT + CTRL + SPACE", "Theme picker", "nova-menu toggle theme", { id = "theme-picker" })
nova.bind_toggle("SUPER + SHIFT + SPACE", "Show or hide the bar", "bar", { id = "bar" })

nova.bind("SUPER + comma", "Dismiss last notification", "nova-shell notifications dismissOne", { id = "dismiss-notification" })
nova.bind("SUPER + SHIFT + comma", "Dismiss all notifications", "nova-shell notifications dismissAll", { id = "dismiss-all-notifications" })
nova.bind("SUPER + ALT + comma", "Open last notification", "nova-shell notifications invokeLast", { id = "open-notification" })
nova.bind("SUPER + SHIFT + ALT + comma", "Notification history", "nova-shell notifications showHistory", { id = "notification-history" })
nova.bind_toggle("SUPER + CTRL + comma", "Do Not Disturb on or off", "notification-silencing", { id = "do-not-disturb" })

nova.bind("SUPER + CTRL + A", "Sound panel", "nova-shell shell toggle nova.audio", { id = "sound-panel" })
nova.bind("SUPER + CTRL + B", "Bluetooth panel", "nova-shell shell toggle nova.bluetooth", { id = "bluetooth-panel" })
nova.bind("SUPER + CTRL + W", "Network panel", "nova-shell shell toggle nova.network", { id = "network-panel" })
nova.bind("SUPER + CTRL + P", "Power panel", "nova-shell shell toggle nova.power", { id = "power-panel" })
nova.bind("SUPER + CTRL + D", "Display panel", "nova-shell shell toggle nova.monitor", { id = "display-panel" })
-- The bar clock's month card, or the Calendar where the bar has no clock.
nova.bind("SUPER + CTRL + ALT + D", "Calendar", "nova-calendar card", { id = "calendar" })
nova.bind("SUPER + CTRL + ALT + W", "Weather", "nova-shell shell toggle nova.weather", { id = "weather" })

-- SUPER + CTRL + a number opens the bar's panels by place: 1 is the leftmost
-- in the bar's right section. A widget with no panel (the tray) is not
-- counted, so the number is the icon's place as it looks.
for panel = 1, 9 do
  nova.bind("SUPER + CTRL + code:" .. (panel + 9), "Panel " .. panel .. " on the bar's right", "nova-shell -q shell togglePanelAt right " .. panel, { id = "bar-panel-" .. panel })
end

nova.bind("SUPER + CTRL + ALT + T", "Show the time", "nova-notification-time", { id = "show-time" })
nova.bind("SUPER + CTRL + ALT + B", "Show the battery left", "nova-notification-battery", { id = "show-battery" })

nova.bind("SUPER + CTRL + I", "Caffeine on or off", "nova-caffeine toggle", { id = "caffeine" })
nova.bind_toggle("SUPER + CTRL + N", "Night light on or off", "nightlight", { id = "night-light" })
nova.bind("SUPER + CTRL + Delete", "Laptop display on or off", "nova-hyprland-monitor-internal toggle", { id = "laptop-display" })
nova.bind("SUPER + CTRL + ALT + Delete", "Mirror the laptop display, or stop", "nova-hyprland-monitor-internal-mirror toggle", { id = "mirror-laptop-display" })
-- The key right of the full stop (code:61, / on a US keyboard, - on an
-- Italian one), wherever the layout puts the slash.
nova.bind("SUPER + code:61", "Scale display up", "nova-hyprland-monitor-scaling up", { id = "scale-up" })
nova.bind("SUPER + ALT + code:61", "Scale display down", "nova-hyprland-monitor-scaling down", { id = "scale-down" })

nova.bind("SUPER + CTRL + Z", "Zoom in", function()
  local zoom = hl.get_config("cursor.zoom_factor") or 1
  hl.config({ cursor = { zoom_factor = zoom + 1 } })
end, { id = "zoom-in" })
nova.bind("SUPER + CTRL + ALT + Z", "Zoom back to normal", function()
  hl.config({ cursor = { zoom_factor = 1 } })
end, { id = "zoom-reset" })

nova.bind("SUPER + CTRL + L", "Lock screen", "nova-system-lock", { id = "lock-screen" })

-- The system menu, unless Settings says the button sleeps or shuts down (nova power button);
-- behind the lock, nothing but the sleep.
nova.bind("XF86PowerOff", "Power button", "nova-power-button press", { id = "power-button", locked = true })

-- The lid goes through nova caffeine, which hands it straight on
-- (nova-system-lid-close, nova-hyprland-monitor-clamshell) unless Caffeine is on.
-- A switch is no key: no description.
nova.bind("switch:on:Lid Switch", nil, "nova-caffeine close", { locked = true })
nova.bind("switch:off:Lid Switch", nil, "nova-caffeine open", { locked = true })
