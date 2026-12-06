# Keys and commands

Every key Nova binds, and the `nova` command's groups. Super+K searches the keys on the computer itself and runs the one you pick, Settings → Keyboard Shortcuts changes them, and `nova help` lists every command.

The number keys, minus, equals and slash are bound by position (the keys a US keyboard has them on), so they are the same keys in every keyboard layout.

## Apps and menus

| Key | Does |
|---|---|
| Super+Space | the menu (the Copilot key too) |
| Super+Alt+Space | the apps |
| Super+Ctrl+C, Super+Ctrl+O | the Capture menu, the Toggle menu |
| Super+Escape | the System menu |
| Super+Ctrl+E | emoji |
| Super+K | every key, searchable |
| Super+Return | a terminal, in the focused terminal's directory |
| Super+Shift+Return, Super+Shift+B | the browser |
| Super+Shift+Alt+B | a private browser window |
| Super+Shift+F | Files |
| Super+Alt+Shift+F | Files, in the focused terminal's directory |
| Super+Shift+N | the editor |
| Super+Ctrl+T | Activity (btop) |
| Calculator key | the Calculator |

## Windows

| Key | Does |
|---|---|
| Super+W | close the window |
| Ctrl+Alt+Delete | close every window |
| Super+arrows, Super+Shift+arrows | focus, swap the window that way |
| Alt+Tab, Alt+Shift+Tab | the next window, the one before |
| Super+T | floating or tiled |
| Super+F, Super+Ctrl+F, Super+Alt+F | full screen; full screen within the tile; full width |
| Super+O | pop out: floating, and pinned on every workspace |
| Super+J | split the other way |
| Super+P | the window at its own size, centred in its tile |
| Super+minus, equals | the window narrower, wider |
| Super+Shift+minus, equals | the window shorter, taller |
| Super+Alt+minus, equals, Super+Shift+Alt+minus, equals | the same, a little |
| Super+Ctrl+minus, equals, Super+Shift+Ctrl+minus, equals | the same, a lot |
| Super+Alt+Home, Super+Home | remember the window's width, give it back |
| Super+drag, Super+right-drag | move, resize |
| Super+Backspace | the window see-through or solid |
| Super+Shift+Backspace | gaps between windows or none |
| Super+Ctrl+Backspace | a lone window square, or full size |

### Groups

| Key | Does |
|---|---|
| Super+G | make the window a group, or undo it |
| Super+Alt+arrows, Super+Alt+G | move the window into the group that way, out of its group |
| Super+Alt+Tab, Super+Alt+Shift+Tab | the next, previous window in the group (also Super+Alt and the wheel) |
| Super+Ctrl+Left, Right | the previous, next window in the group |
| Super+Alt+1 to 5 | the group's first to fifth window |

## Workspaces and displays

| Key | Does |
|---|---|
| Super+1 to Super+0 | workspace 1 to 10 |
| Super+Shift+1 to 0 | move the window there |
| Super+Shift+Alt+1 to 0 | move the window there, and stay here |
| Super+Tab, Super+Shift+Tab | the next, previous workspace with windows (also Super and the wheel) |
| Super+Ctrl+Tab | the workspace you were on |
| Super+S, Super+Alt+S | the scratchpad; move the window there |
| Super+Shift+Alt+arrows | move the workspace to the display that way |
| Ctrl+Alt+Tab, Ctrl+Alt+Shift+Tab | the next, previous display |
| Super+slash, Super+Alt+slash | scale the display up, down |
| Super+Ctrl+Delete | the laptop's display on or off; in Monitor only, on until a monitor is plugged in or out ([Displays](hardware.md#displays)) |
| Super+Ctrl+Alt+Delete | mirror the laptop's display, or stop |
| Super+Ctrl+Z, Super+Ctrl+Alt+Z | zoom in, back to normal |

Four fingers sideways on a touchpad go through the workspaces with windows, as Super+Tab does.

## Capture and the clipboard

| Key | Does |
|---|---|
| Print | a screenshot: click a window or drag a region |
| Alt+Print | start or stop a screen recording |
| Super+Print | pick a color off the screen |
| Super+Ctrl+Print | copy the text in a region (OCR, after `sudo pacman -S tesseract-data-eng`) |
| Super+C, Super+V, Super+X | copy, paste, cut in any window, a terminal too |
| Super+Ctrl+V | the clipboard's history |

## The desktop

| Key | Does |
|---|---|
| Super+Ctrl+L | lock |
| Super+D | dictation: hold and speak, or tap for hands-free; Esc cancels |
| Super+Ctrl+I | Caffeine |
| Super+Ctrl+N | night light |
| Super+Shift+Space | hide or show the bar |
| Super+Ctrl+Space, Super+Shift+Ctrl+Space | the background picker, the theme picker |
| Super+comma, Super+Shift+comma | dismiss the last notification, all of them |
| Super+Ctrl+comma | Do Not Disturb |
| Super+Alt+comma, Super+Shift+Alt+comma | open the last notification, the history |
| Super+Ctrl+A, B, W, P, D | the sound, Bluetooth, network, power, display panel |
| Super+Ctrl+Alt+D, Super+Ctrl+Alt+W | the clock's calendar (the Calendar, with the clock off the bar), the weather |
| Super+Ctrl+Alt+T, Super+Ctrl+Alt+B | the time, the battery left, in a notification |
| Super+Ctrl+1 to 9 | the panels on the bar's right, by place |

Volume, brightness, keyboard light, touchpad and media keys work on the lock screen too. With Alt, volume and brightness move in finer steps, and with Shift brightness goes to full or to its lowest. The brightness keys act on the display with the pointer on it: the laptop's own screen, or a monitor, whose own brightness they set ([monitors](hardware.md#a-monitors-brightness)). Shift+Mute switches to the next output, and Shift+Play to the next media player; Alt+Play and Alt+Shift+Play go to the next track and the one before, for a keyboard without those keys.

## Changing a key

Settings → Keyboard Shortcuts lists every key by section. Click a shortcut's keys and press the new ones: keys another shortcut has, or that are for typing (no Super), for apps (Ctrl or Alt with a key, or F1 to F12 alone) or for the text consoles (Ctrl+Alt+F1 to F12), are refused, and the row says why. Each has a switch to turn it off and Restore Default; Restore All Defaults puts every one back. A row whose keys Hyprland did not take says so. `nova shortcuts` does the same in a terminal:

```sh
nova shortcuts                                  # every shortcut, by section, with its id
nova shortcuts set close-window "SUPER + Q"     # Close window on other keys
nova shortcuts off browser                      # Super+Shift+B does nothing
nova shortcuts reset close-window               # back on the keys it comes with
nova shortcuts reset --all
```

A shortcut is named by its id, the last column of `nova shortcuts`, or by the keys it has now. A key is named as it is without Shift: `SUPER + SHIFT + 1`, not `SUPER + exclam`. The changes are kept in `~/.config/hypr/shortcuts.lua`, which Nova reads before it binds its keys, and take effect at once.

If a change leaves you without a working desktop, go to a text console (Ctrl+Alt+F3), log in and run `nova shortcuts reset --all`: it works even when the config has a mistake in it, and the running Hyprland takes it at once. Deleting `~/.config/hypr/shortcuts.lua` does the same from the next login.

Keys of your own go in `~/.config/hypr/bindings.lua`, which Hyprland reads after Nova's keys. A key of yours on keys Nova already uses does not replace Nova's: both run. To replace one of Nova's there, unbind it first and bind it again:

```lua
hl.unbind("SUPER + SPACE")
nova.bind("SUPER + SPACE", "Nova menu", hl.dsp.global("nova:menu-root"))
```

Nova's keys for the menus, the panels, the notifications and the media player are the shell's own shortcuts, `nova:<name>`, and `hyprctl globalshortcuts` lists them. A command that does the same, such as `nova-menu toggle root`, works on a key too, but starts a few programs each time it is pressed.

A key of yours with a description shows in Settings under Your Own. Nova's own are in `/usr/share/nova/default/hypr/keys/`.

## The nova command

`nova <group> …` reaches every part of Nova; `nova help <group>` lists a group's commands.

| Group | For |
|---|---|
| `nova settings <page>`, `nova menu summon <entry>`, `nova welcome` | open Settings at a page, the menu at an entry, the welcome again |
| `nova theme`, `nova font`, `nova bar` | themes and backgrounds, the font, the bar ([themes](themes.md)) |
| `nova apps` | the App Center in a terminal ([apps](apps.md)) |
| `nova update`, `nova recovery` | updates, and the boot menu's snapshots ([updates](updates.md)) |
| `nova doctor` | look the system over; `--bundle` writes a file for a bug report |
| `nova version` | which Nova this is: its release, its kernel and its Arch snapshot (`nova --version` too) |
| `nova power`, `nova sleep report` | power modes, the discrete GPU, sleep, the undervolt; how each recent sleep went ([power](power.md)) |
| `nova dictation`, `nova calendar`, `nova calculator` | the apps of those names |
| `nova caffeine`, `nova idle`, `nova nightlight`, `nova notification schedule` | keeping awake, the waits before the lock and the screen off, the night light, Do Not Disturb's hours |
| `nova monitor`, `nova input`, `nova display text size` | displays, keyboard and mouse, text size |
| `nova shortcuts` | the keyboard shortcuts: list them, change one, turn one off, restore them |
| `nova time`, `nova locale` | the time zone, network time and the clock; the language apps use and the region's formats |
| `nova audio`, `nova bluetooth`, `nova network band`, `nova dns` | sound, Bluetooth, Wi-Fi band, DNS |
| `nova privacy` | what sandboxed (Flatpak) apps may use: the camera, the microphone, the location and more; `reset <app>` makes one ask again |
| `nova battery`, `nova screentime` | battery life and its limit, Screen Time |
| `nova restart shell\|audio\|wifi\|bluetooth` | start a part of the desktop again |
| `nova patch` | fixes for one computer ([patches](patches.md)) |
| `nova usb` | make an installer stick ([install](install.md)) |
