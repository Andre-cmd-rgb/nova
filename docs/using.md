# Using Nova

Choose Nova on the login screen and log in. The first time, a short welcome lets you pick a look and try the five keys that matter. Skip it if you like: `nova welcome` shows it again.

Super is the key with the Windows logo.

## The first minute

- **Super+Space** finds anything. Type the name of an app, a setting ("wifi", "dark mode") or a sum, and press Return.
- **Super+Return** opens a terminal, **Super+Shift+B** the browser, **Super+Shift+F** your files.
- **Super+W** closes the window you are in. Windows have no buttons for it.
- **Super+K** shows every key. [Here](keys.md) is the whole list.

## Windows

Windows tile: a new one takes its share of the screen beside the others, and they fill the gap when one closes. You arrange them with the keyboard or the mouse.

| To | Press |
|---|---|
| go to another window | Super+arrows, or point at it |
| swap two windows | Super+Shift+arrows |
| let a window float, or tile it again | Super+T |
| move or resize one | hold Super and drag with the left or the right button |
| fill the screen | Super+F |

**Workspaces** are desks side by side. Super+1 to Super+0 go to one, and with Shift they take the window along. Super+Tab, or a swipe with three fingers on the touchpad, goes to the next one with windows on it. The numbers at the left of the bar are the desks: the bright ones have windows on them.

## The menu

<img src="images/menu.jpg" alt="The Nova menu in the middle of the screen: a search field over Apps, Capture, Toggle, Style, Power Mode, Settings, App Center and System" width="720">

Super+Space opens it, and the star at the left of the bar does too. Type to search, or go through the list with the arrows. It finds the windows you have open too, by their title, on whichever workspace they are. It works out sums and conversions as you type them: `15% of 80`, `5 km in miles`. Return copies the answer.

Super+Esc opens its last entry, **System**: lock, sleep, log out, restart, shut down.

Entries of your own go in `~/.config/nova/menu.jsonc`, laid over Nova's (`/usr/share/nova/default/menu.jsonc`).

## The bar

Workspaces on the left, the clock in the middle, and sound, network, Bluetooth and battery on the right. Click one for its panel. Drag one to move it. Super+B goes there without the mouse: the arrows move along it, Return clicks, Esc leaves. Settings → Menu Bar shows and hides them.

When an app uses your camera, your microphone or your screen, the bar says so, and names the app when you point at it. A click on the sign for your screen stops the sharing.

## Settings

Open it from the menu, or with `nova settings`. The search at the top finds a setting by any word for it. A change takes effect at once. A change that could leave a display dark goes back by itself after 15 seconds unless you keep it.

What Nova has no switch for is in files of yours. Nova never rewrites them, but for `shell.json`, where Settings keeps the bar:

| File in `~/.config/nova` | For |
|---|---|
| `hypr/bindings.lua` | your own keys |
| `hypr/monitors.lua`, `hypr/input.lua` | displays, keyboard, mouse and touchpad |
| `hypr/looknfeel.lua` | gaps, borders, animations |
| `hypr/autostart.lua` | programs that start with Nova |
| `shell.json` | the bar |
| `menu.jsonc` | the menu |
| `themes/` | [themes of your own](themes.md#your-own-theme) |

The files in `hypr/` are Hyprland's own language, described in [Hyprland's wiki](https://wiki.hypr.land). `~/.config/hypr` is for other Hyprland desktops: Nova never reads it.

## Every day

- **Pictures of the screen.** Print freezes the screen: click a window, or drag over a part of it. Alt+Print records it, and stops again. Super+Ctrl+Print copies the words in a picture. What one of these still needs, it offers to install.
- **Copy and paste.** Super+C, Super+V and Super+X work in every window, in a terminal too. Super+Ctrl+V brings back what you copied before.
- **Look at a file.** In Nautilus, the file manager of GNOME, the space bar shows a picture, a PDF or a text without opening it.
- **USB sticks and disks.** One you plug in is ready at once, and a notification offers to open it. Eject it before you pull it out: there, or beside its name in your files.
- **Notifications.** Super+comma sends the last one away, Super+Shift+Alt+comma lists what came, and Super+Ctrl+comma holds them all back until you press it again.
- **A timer.** Type `timer 10 min tea` in the menu. Typing `timer` alone lists those running, to stop one.
- **Keep the screen on.** Super+Ctrl+I, for a film or a talk.
- **A second display.** In Settings → Displays, drag each one to where it stands. **Use as** makes one the main display, or shows the same on both. For a talk, type `mirror` in the menu: the laptop's picture goes to the projector, and back the same way.
- **An app that hangs.** Type `force quit` in the menu and pick it. What it had not saved is lost.
- **Battery.** Settings → Battery says how long the charge lasts and which apps used it. Where the laptop allows it, charging can stop below full, which is kinder to the battery. Left locked on battery, the computer goes to sleep a quarter of an hour after its screen turned off, unless something is at work on it. Films in mpv are decoded by the graphics card, which takes less of it; a line `hwdec=` in mpv's own settings decides otherwise.
- **Evenings.** Super+Ctrl+N makes the screen warmer. Settings → Displays does it every evening by itself.
- **Lock.** Super+Ctrl+L. The screen also locks when you have been away for a while: Settings → Lock Screen says how long.

## Dictation

It is a package of its own: get it in Settings → Dictation, or with `sudo pacman -S nova-dictation`. Hold Super+D, speak, and let go: the words are written where the cursor is. It runs on your computer, and nothing you say leaves it. The first time, it offers to download its speech model.

## Updates

Nova updates with the rest of CachyOS. Settings → Software Update, or `nova update` in a terminal, updates everything at once. `sudo pacman -Syu` is just as good.

If something does not work, `nova doctor` looks for what is wrong and says how to put it right.
