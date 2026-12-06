-- Menus, panels, notifications, switches, the display, the lock, and the lid.

-- The menus, the panels and the notifications are the shell's keys: Hyprland
-- hands each to the shell as a global shortcut, nova:<name>
-- (src/shell/services/ShellKeys.qml), and starts no process for it. As a
-- command (`nova menu toggle`, `nova-shell shell toggle`), a press started a
-- process that ran sh, nova-menu's bash and nova-shell, 2 to 4 ms before the
-- shell heard of it. Without the shell (it is starting, restarting or gone)
-- such a key does nothing, as the command did: it had nothing to reach
-- either, and said so where nobody saw it.
local function shell(name) return hl.dsp.global("nova:" .. name) end

nova.section("System")

nova.bind("SUPER + SPACE", "Nova menu", shell("menu-root"), { id = "nova-menu" })
-- The Copilot key sends SUPER + SHIFT + F23 (code:201). It is the same menu
-- as SUPER + SPACE, so it is listed nowhere: no description.
nova.bind("SUPER + SHIFT + code:201", nil, shell("menu-root"))
nova.bind("SUPER + ALT + SPACE", "Apps menu", shell("menu-apps"), { id = "apps-menu" })
nova.bind("SUPER + ESCAPE", "System menu", shell("menu-system"), { id = "system-menu" })
nova.bind("SUPER + CTRL + O", "Toggle menu", shell("menu-toggle"), { id = "toggle-menu" })
nova.bind("SUPER + K", "Search keyboard shortcuts", "nova-menu-keybindings", { id = "search-shortcuts" })
nova.bind("SUPER + CTRL + E", "Emoji", shell("panel-emojis"), { id = "emoji" })
nova.bind("SUPER + CTRL + SPACE", "Background picker", shell("menu-background"), { id = "background-picker" })
nova.bind("SUPER + SHIFT + CTRL + SPACE", "Theme picker", shell("menu-theme"), { id = "theme-picker" })
nova.bind_toggle("SUPER + SHIFT + SPACE", "Show or hide the bar", "bar", { id = "bar" })

nova.bind("SUPER + comma", "Dismiss last notification", shell("notification-dismiss"), { id = "dismiss-notification" })
nova.bind("SUPER + SHIFT + comma", "Dismiss all notifications", shell("notification-dismiss-all"), { id = "dismiss-all-notifications" })
nova.bind("SUPER + ALT + comma", "Open last notification", shell("notification-open"), { id = "open-notification" })
nova.bind("SUPER + SHIFT + ALT + comma", "Notification history", shell("notification-history"), { id = "notification-history" })
nova.bind_toggle("SUPER + CTRL + comma", "Do Not Disturb on or off", "notification-silencing", { id = "do-not-disturb" })

nova.bind("SUPER + CTRL + A", "Sound panel", shell("panel-audio"), { id = "sound-panel" })
nova.bind("SUPER + CTRL + B", "Bluetooth panel", shell("panel-bluetooth"), { id = "bluetooth-panel" })
nova.bind("SUPER + CTRL + W", "Network panel", shell("panel-network"), { id = "network-panel" })
nova.bind("SUPER + CTRL + P", "Power panel", shell("panel-power"), { id = "power-panel" })
nova.bind("SUPER + CTRL + D", "Display panel", shell("panel-monitor"), { id = "display-panel" })
-- The bar clock's month card, or the Calendar where the bar has no clock.
nova.bind("SUPER + CTRL + ALT + D", "Calendar", "nova-calendar card", { id = "calendar" })
nova.bind("SUPER + CTRL + ALT + W", "Weather", shell("panel-weather"), { id = "weather" })

-- SUPER + CTRL + a number opens the bar's panels by place: 1 is the leftmost
-- in the bar's right section. A widget with no panel (the tray) is not
-- counted, so the number is the icon's place as it looks.
for panel = 1, 9 do
  nova.bind("SUPER + CTRL + code:" .. (panel + 9), "Panel " .. panel .. " on the bar's right", shell("panel-right-" .. panel), { id = "bar-panel-" .. panel })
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
