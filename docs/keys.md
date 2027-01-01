# Keys

Super is the key with the Windows logo. Super+K shows every key on the computer itself: type to search, and Return runs the one you pick.

These five are enough to start:

| Keys | What they do |
|---|---|
| Super+Space | Find anything: apps, settings, the answer to a sum |
| Super+Return | Open a terminal |
| Super+T | Float a window, or tile it again |
| Super+W | Close the window |
| Super+Ctrl+L | Lock the screen |

## Changing them

Settings → Keyboard Shortcuts: click a shortcut's keys and press the new ones, or switch it off. A terminal does the same:

```sh
nova shortcuts                                # every shortcut, with its name
nova shortcuts set close-window "SUPER + Q"   # other keys for one
nova shortcuts off close-window               # none
nova shortcuts reset --all                    # all as they came
```

Keys for programs of your own go in `~/.config/nova/hypr/bindings.lua`:

```lua
nova.bind("SUPER + SHIFT + M", "Music", "spotify")
```

Keys Nova already has run both things: free them first with `nova shortcuts off`, or in Settings. If a mistake in that file leaves you stuck, press Ctrl+Alt+F3, log in there, and move the file away.

The number keys, `-`, `=` and `/` are the keys in those places on a US keyboard, whatever your layout prints on them. On a few layouts one of them types a letter Nova uses, as `/` does in Turkish F and bépo: that letter's shortcut has the key, and the other has none until you give it one in Settings.

The rest of this page is made from Nova's own list of keys.

<!-- keys -->

## Windows

| Keys | What they do |
|---|---|
| Super+W | Close window |
| Ctrl+Alt+Delete | Close all windows |
| Super+T | Float or tile window |
| Super+F | Full screen |
| Super+Ctrl+F | Full screen within the tile |
| Super+Alt+F | Full width |
| Super+O | Pop window out, floating on every workspace |
| Super+J | Split the other way |
| Super+P | Window at its own size in its tile |
| Super+Alt+Home | Remember window width |
| Super+Home | Restore window width |
| Super+Backspace | Make window see-through or solid |
| Super+Shift+Backspace | Gaps between windows on or off |
| Super+Ctrl+Backspace | Lone window square or full size |
| Super+← → ↑ ↓ | Focus window to the left, to the right, above, below |
| Super+Shift+← → ↑ ↓ | Swap window to the left, to the right, up, down |
| Alt+Tab | Next window |
| Shift+Alt+Tab | Previous window |
| Super+- | Make window narrower |
| Super+= | Make window wider |
| Super+Shift+- | Make window shorter |
| Super+Shift+= | Make window taller |
| Super+Alt+- | Make window narrower a little |
| Super+Alt+= | Make window wider a little |
| Super+Shift+Alt+- | Make window shorter a little |
| Super+Shift+Alt+= | Make window taller a little |
| Super+Ctrl+- | Make window narrower a lot |
| Super+Ctrl+= | Make window wider a lot |
| Super+Shift+Ctrl+- | Make window shorter a lot |
| Super+Shift+Ctrl+= | Make window taller a lot |
| Super+Drag | Move window |
| Super+Right Drag | Resize window |
| Super+G | Group window, or undo the group |
| Super+Alt+G | Move window out of its group |
| Super+Alt+← → ↑ ↓ | Move window into the group to the left, to the right, above, below |
| Super+Alt+Tab, Super+Ctrl+→, Super+Alt+Scroll Down | Next window in group |
| Super+Shift+Alt+Tab, Super+Ctrl+←, Super+Alt+Scroll Up | Previous window in group |
| Super+Alt+1 … 5 | Window 1 to 5 of the group |

## Workspaces

| Keys | What they do |
|---|---|
| Super+1 … 0 | Switch to workspace 1 to 10 |
| Super+Shift+1 … 0 | Move window to workspace 1 to 10 |
| Super+Shift+Alt+1 … 0 | Move window to workspace 1 to 10, staying here |
| Super+Tab, Super+Scroll Down | Next workspace |
| Super+Shift+Tab, Super+Scroll Up | Previous workspace |
| Super+Ctrl+Tab | Back to the last workspace |
| Super+S | Show or hide the scratchpad |
| Super+Alt+S | Move window to the scratchpad |
| Ctrl+Alt+Tab | Next display |
| Shift+Ctrl+Alt+Tab | Previous display |
| Super+Shift+Alt+← → ↑ ↓ | Move workspace to the display on the left, on the right, above, below |

## Apps

| Keys | What they do |
|---|---|
| Super+Return | Terminal |
| Super+Shift+Return, Super+Shift+B | Browser |
| Super+Shift+Alt+B | Private browser window |
| Super+Shift+F | Files |
| Super+Shift+Alt+F | Files, in the terminal's folder |
| Super+Shift+N | Editor |
| Super+Ctrl+T | Activity |
| Calculator | Calculator |

## Screenshots and Recording

| Keys | What they do |
|---|---|
| Print, Selective Screenshot | Screenshot |
| Shift+Print | Mark up the last screenshot |
| Alt+Print | Start or stop screen recording |
| Super+Print | Pick a color |
| Super+Ctrl+Print | Copy text from the screen |
| Super+Ctrl+C | Capture menu |

## System

| Keys | What they do |
|---|---|
| Super+Space, Star | Nova menu |
| Super+Alt+Space | Apps menu |
| Super+Esc | System menu |
| Super+Ctrl+O | Toggle menu |
| Super+K | Search keyboard shortcuts |
| Super+Ctrl+E | Emoji |
| Super+Ctrl+Space | Background picker |
| Super+Shift+Ctrl+Space | Theme picker |
| Super+Shift+Space | Show or hide the bar |
| Super+B | Go to the bar |
| Super+, | Dismiss last notification |
| Super+Shift+, | Dismiss all notifications |
| Super+Alt+, | Open last notification |
| Notification Center, Super+Shift+Alt+, | Notifications |
| Super+Ctrl+, | Do Not Disturb on or off |
| Super+Ctrl+A | Sound panel |
| Super+Ctrl+B | Bluetooth panel |
| Super+Ctrl+W | Network panel |
| Super+Ctrl+P | Power panel |
| Super+Ctrl+D, Display | Display panel |
| Super+Ctrl+Alt+D | Calendar |
| Super+Ctrl+Alt+W | Weather |
| Super+Ctrl+1 … 9 | Panel 1 to 9 on the bar's right |
| Super+Ctrl+Alt+T | Show the time |
| Super+Ctrl+Alt+B | Show the battery left |
| Super+Ctrl+I | Caffeine on or off |
| Super+Ctrl+N | Night light on or off |
| Super+Ctrl+Delete | Laptop display on or off |
| Super+Ctrl+Alt+Delete | Mirror the laptop display, or stop |
| Super+/ | Scale display up |
| Super+Alt+/ | Scale display down |
| Super+Ctrl+Z | Zoom in |
| Super+Ctrl+Alt+Z | Zoom back to normal |
| Super+Ctrl+L | Lock screen |
| Power | Power button |
| Super+C | Copy |
| Super+V | Paste |
| Super+X | Cut |
| Super+Ctrl+V | Clipboard history |
| Volume Up, Volume Down | Volume up, down |
| Mute | Mute |
| Mic Mute | Mute the microphone |
| Brightness Up, Brightness Down | Brightness up, down |
| Shift+Brightness Up | Full brightness |
| Shift+Brightness Down | Lowest brightness |
| Keyboard Light Up, Keyboard Light Down | Keyboard light brighter, dimmer |
| Keyboard Light | Keyboard light level |
| Touchpad | Touchpad on or off |
| Touchpad On | Touchpad on |
| Touchpad Off | Touchpad off |
| Wi-Fi, Airplane Mode | Wi-Fi on or off |
| Alt+Volume Up Volume Down | Volume up a little, down a little |
| Alt+Brightness Up Brightness Down | Brightness up a little, down a little |
| Next, Alt+Play | Next track |
| Pause, Play | Play or pause |
| Previous, Shift+Alt+Play | Previous track |
| Eject | Eject |
| Shift+Mute | Next sound output |
| Shift+Pause, Shift+Play | Next media player |

## Dictation

| Keys | What they do |
|---|---|
| Super+D | Dictation (hold to speak, tap for hands-free) |

<!-- /keys -->

Dictation is there only with its package, [nova-dictation](using.md#dictation).
