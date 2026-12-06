# Using Nova

The desktop day to day: the first minutes, the menu, the bar, Settings and the apps that come with Nova. Every key and command is in [Keys and commands](keys.md).

## New to a tiling desktop?

Nova runs on Hyprland, a tiling window manager. Sixty seconds of how it works:

- **Windows tile.** A new window takes its share of the screen beside the others, rather than piling on top. Super+T lets one float, as on other desktops; Super+drag moves it, Super+right-drag resizes it.
- **Windows have no title-bar buttons.** Super+W closes the window you are in.
- **Workspaces are your desks.** Super+1 to Super+0 go to desk 1 to 10, and Super+Shift with a number takes the window along. The numbers at the left of the bar are the desks in use. On a touchpad, four fingers sideways go to the next one.
- **Super+Space is the way in.** Type the name of an app, a setting ("wifi", "dark mode"), or a sum, and press Return.
- **Super+K lists every key**, searchable, and runs the one you pick. Settings → Keyboard Shortcuts changes them.
- **Super+Return** opens a terminal, **Super+Shift+B** the browser, **Super+Shift+F** Files.

Super is the key with the Windows logo.

## The first minutes

- The computer starts into the lock screen. The first unlock after a start takes your password; after that a fingerprint works too, if you enrolled one.
- The welcome comes after the first unlock, one page each for what the installer could not set: Wi-Fi when there is no connection, the theme, the night light, Chrome when there is no browser and none on its way, and the few keys worth learning. Closing it ends it; `nova welcome` opens it again.
- `nova help` lists every command, and `nova help <group>` one group's.

## The menu

<img src="images/menu.jpg" alt="The Nova menu in the middle of the screen: a search field, then Apps, Capture, Toggle, Style, Power Mode, Settings, App Center, Update and System" width="720">

Super+Space opens it. Type to search, or go down the list:

| Entry | Holds |
|---|---|
| Apps | the installed apps (Super+Alt+Space opens it here) |
| Capture | screenshot, screen recording (with or without sound), text by OCR, a color off the screen, emoji |
| Toggle | Caffeine, Do Not Disturb, Night Light, Screen Time, the bar, window gaps; the laptop display and touchpad where there is one |
| Style | theme, background, font, a see-through bar |
| Power Mode | the power mode, plugged in or on battery, each its own, on a computer with a battery |
| Settings, App Center | open them |
| Update | Nova's, the apps' and firmware updates, restarting a part of the desktop, the time zone, your password |
| System | lock, suspend, hibernate, log out, restart, restart to recovery, shut down; the last four ask first |

A search finds more than the entries:

- **Settings' pages**, by name or by a word for what is on them: volume, trackpad, dark mode.
- **A sum or a conversion**: `2*(3+4)`, `15% of 80`, `5 km in miles`, `72 f in c`. The answer is the first row: Return copies it, Ctrl+Return opens it in the Calculator. Currencies are left out, as their rates would need the network.

Each thing is listed once: where an entry of the menu and an app open the same thing, the app's row stays, with its icon. It finds no files and no apps that are not installed: the [App Center](apps.md) does those.

Entries of your own go in `~/.config/nova/menu.jsonc`, laid over Nova's (`/usr/share/nova/default/menu.jsonc`) entry by entry, a field at a time.

## The bar

The bar is along the top. From the left: the menu's star and the workspaces; in the middle a mark for a screen recording, Night Light, Do Not Disturb or Caffeine while it is on, then the clock, the keyboard layout, the weather and the update badge; on the right the tray, Bluetooth, mobile data, the network, sound and power. A widget shows only where it applies.

While an app uses the camera or the microphone, or shares the screen, an icon for it shows left of the tray, in the alert colour; its tooltip names the app ("Camera: Firefox"), and a click opens Settings → Privacy. An app installed from Arch's packages is not sandboxed and needs no permission for any of these; a Flatpak app asks first, and Settings → Privacy shows and changes its answers (`nova privacy`).

- **Click** a widget for its panel; right-click the star for a terminal.
- **Drag** a widget to move it. The [see-through bar](themes.md#a-see-through-bar) is switched in Settings → Menu Bar.
- **Settings → Menu Bar** switches the optional widgets: the clock, the weather and the privacy indicator (on at first), media, microphone, the active window, CPU, graphics, memory and Screen Time. The clock's switch is in Settings → Date & Time too.
- **Wi-Fi at a school or an office** (WPA Enterprise, such as eduroam): click the network in the network panel, then give your identity (`name@school.edu`) and password. The panel signs in the way most schools and offices use, PEAP with MSCHAPv2; a network that wants a certificate of your own, or another way of signing in, cannot be joined from it yet. Settings → Wi-Fi sends enterprise networks to the panel, known ones too when their saved password stops working. Nova first checks that the network's server is the real one: its certificate has to come from an authority the system trusts, and be for the domain after the @ in your identity. With no domain there (no @, or an address such as `name@10.0.0.1`), or with a mail address's (`name@gmail.com`, `name@outlook.com`: the mail service's domain is not the network's), the prompt asks for the server's domain under the identity, such as `uni.it` (your school or office gives it), and joins nothing without one: a trusted authority alone proves little, as anyone can get a certificate for some domain of their own. A domain that many organizations share, such as `co.uk`, `ac.uk` or `edu.au`, is too broad for that, and the prompt asks for your school's or office's own. Without the domain, the one way on is **Join Without Checking**, which the prompt then offers. If the check fails, the row says *Could not confirm this is the real network*, with **Edit** and **Join Without Checking**. Edit brings back what you typed, and the server's domain that was checked, to change: a server may use another domain than your identity's (`ana@studenti.unimi.it` signing in at `radius.unimi.it` needs `unimi.it`), and the domain you type there is the one checked. Many schools sign their own certificates, but a network that fails the check can also be someone nearby posing as it to get your password. Joining without checking saves the network that way: from then on it joins unchecked, wherever a network of that name is, until you forget it (the cross on its row, or Settings → Wi-Fi). Later tries from the same prompt are unchecked too, and a line under the fields says so, until you change what you typed: then the server is checked again. A wrong password brings no offer: the prompt asks for it again. Telling the two apart takes the system journal, which an account in the `wheel` group can read, as the one the installer makes is; without it, the row says *Passphrase required* for both, with no offer. Before the server is checked, the identity that goes out in the clear, to any access point that answers, is `anonymous@` your identity's domain, as eduroam's own profiles have it; with no domain in your identity there is none to give, and your own identity goes out. A server that turns the anonymous identity away before it shows its certificate is tried once more with your own identity outside. Either way, your password goes only to a server that passed the check. Escape while the panel is joining stops the join, and takes away the profile it was making. When the network already has a profile that something else made and that holds the server to its name, such as one an eduroam installer made with its school's certificate, and your identity's domain is that profile's, the panel asks for no domain and offers no join without the check: a line under the fields says it checks the server the way the saved settings do. Nova then makes its own profile with that one's checks (the TLS versions it allows too), its way of signing in and its outer identity, and never changes the other one. It keeps its own copy of that profile's certificate, which only you can change, in `~/.local/share/nova/wifi-certificates/`, and what it checks is the very file it copies or names, where the links on its way led when it looked: a folder on that way that another account swaps for a link while Nova checks makes the profile check too little. A certificate file that belongs to the system (root), such as the system's own list of authorities that many school guides name, it uses where it is, so that it follows the system's updates; one in `/tmp`, or in a folder below it, it copies too, as such a file can go and someone else's take its name, and one on a remote folder (one mounted with FUSE, such as `sshfs`, or a network share, NFS or SMB) as well, as its owners are only what that program or server says. The copy goes when Nova deletes its profile; when you forget the network, it goes at your next join of a school or office network. If the server fails those checks, the row says *Could not confirm this is the real network*, with no offer, and the line says that someone may be posing as the network to get your password, and how to go on if your school or office changed its server: forget the network, then join again with Nova's own check. A profile that trusts an authority without naming the server (the system's whole list, or a school's authority alone), names only a part of it, names it by an email address or by a domain many share (such as `co.uk`), or trusts a certificate file that other accounts on the computer could change (one they own or can write to, or one below a folder they can write to, other than `/tmp`, where no one can rename or delete another's files), or a folder of certificates that they could change or add to (one they can write to, or one below such a folder, so any folder in `/tmp` too, one whose certificates lead through or into such a folder, or into `/proc`, `/sys` or `/dev`, or one on a remote folder, FUSE such as `sshfs` or a network share), or a certificate or folder of them that is not there, where another account could put it (below a folder they own or can write to, `/tmp` too, which a restart empties), checks too little: the panel checks the server its own way, and a line under the fields says that profile is there, as the computer may fall back to it: forget the network to remove it. Once joined, Nova deletes the profiles it saved for that network before, and keeps any other, such as one that signs in with a certificate of your own; a profile of Nova's that checks the server stays too when you joined without checking.
- **Tray icons**: right-click one for its menu, which ends with **Quit**: it ends the app for good, background processes and all. To hide an icon, switch it off in Settings → Menu Bar.
- `nova bar remove <id>`, `nova bar put <id>` and `nova bar defaults` change the rest. The bar's [own notes](../src/shell/plugins/bar/README.md) list every widget.

## Settings

Open it from the menu, or with `nova settings <page>`. A page shows only where the computer has what it needs (a Wi-Fi card, a battery, a modem).

**Search** at the top of the sidebar finds a page, a section or a setting by its name or by a word for it: `resolution`, `dark mode`, `lid`, `tap to click`. Start typing anywhere in the window, or press Ctrl+F; pick with the arrows and Return, or a click, and the page opens at that setting, lit for a moment. A setting the page shows only when it applies (Stop charging at, with no charge limit on) is said so under the page, until it shows. Scroll while the page fills in, and it stays where you put it. Esc clears the search.

| Page | What is on it | `nova settings` |
|---|---|---|
| Wi-Fi | the radio, networks, and the connection's address, band and DNS | `wifi` |
| Bluetooth | the radio, Bluetooth Low Energy, devices | `bluetooth` |
| Mobile Data | on or off, the SIM's PIN, signal and data used | `mobile-data` |
| Notifications | [Do Not Disturb](#do-not-disturb) and its hours | `notifications` |
| Sound | outputs, inputs, volumes | `sound` |
| Displays | resolution, refresh rate, scale, rotation, arrangement (kept for each set of displays); whether the laptop's display stays on when a monitor is plugged in; the [night light](#night-light) | `displays` |
| Keyboard & Mouse | layouts, key repeat, pointer speed, scrolling, tap to click | `keyboard` |
| Keyboard Shortcuts | every shortcut by section, its keys changed or turned off; Restore Default ([keys](keys.md#changing-a-key)) | `shortcuts` |
| Dictation | the speech model, the microphone, the last dictation, your spellings | `dictation` |
| Printers | printers, their queues and ink; Add Printer | `printers` |
| Battery | measured battery life, health, where a battery that ends early runs out, charge limit, the lid and the power button | `battery` |
| Performance | the power mode, the discrete GPU, the undervolt | `performance` |
| Screen Time | where your time went, per app; `nova screentime forget <app>` deletes one app's | `screentime` |
| Appearance | theme, background, font, text size, window borders ([themes](themes.md)) | `appearance` |
| Menu Bar | see-through, optional widgets, which tray icons show | `bar` |
| Lock Screen | password, the wait before the lock, how long the locked screen stays on, fingerprints | `lock` |
| Privacy | which apps use the camera, the microphone and the screen now; what uses your location; what sandboxed (Flatpak) apps may use, and Reset | `privacy` |
| Default Apps | browser, editor, terminal | `apps` |
| Language & Region | the language apps use, and the region's formats for dates, times, numbers, money and units | `language` |
| Date & Time | network time or the clock set by hand, the time zone, the menu bar clock's 24-hour time and date | `date-time` |
| Software Update | Nova's updates, firmware, release candidates, Check for problems, a bug report (the apps' updates are in the [App Center](apps.md)) | `updates` |
| About | the version and the computer | `about` |

A change of display settings goes back by itself after 15 seconds unless you keep it.

## Everyday

### Calendar

<img src="images/calendar.jpg" alt="The calendar at a week, with events on each of its days, and the tasks beside it" width="720">

Events and tasks by day, week or month: from the clock's card, or `nova calendar [day|week|month] [date]` (`2026-10-29`, `tomorrow`, `next friday`). Super+Ctrl+Alt+D opens the clock's card, and the Calendar itself where the clock is off the menu bar (`nova calendar card`).

- Drag an event to move it, its bottom edge to change its end, or across empty hours to make one. Tasks go onto a day, a time or the list beside.
- **Add Account** syncs with iCloud (with an app-specific password) or any CalDAV server, both ways, offline edits included; an iCal link can be subscribed to, read-only. Google sign-in is not available yet.
- Reminders come as notifications. Keys: arrows step, T is today, D, W and M the view, N a new event, / searches.

Your calendar is a file, `~/.local/share/nova/calendar/calendar.ics`. More in the calendar's [own notes](../src/shell/plugins/calendar/README.md).

### Dictation

Hold Super+D and speak; the words are pasted where the cursor is when you let go. A tap instead listens until the next press, up to ten minutes. Esc cancels until the words are pasted.

- It runs on your computer, on its integrated graphics where it has them (on a ThinkPad P1, twice as fast as on its processor, which is left free) and on its processor otherwise, with NVIDIA's Parakeet model, in 25 European languages. Nothing you say leaves it.
- The speech model, 669 MB, is downloaded once: the first Super+D offers it, the next downloads it. It takes memory only while you dictate, about 0.9 GB (on integrated graphics most of it is graphics memory, which is the computer's own): it loads as you start speaking, in under half a second, and goes once the words are pasted. Its file stays in the system's file cache, which makes the next start quick and is given back whenever memory is needed.
- Fillers ("uh", "um") are left out, a stumbled word is written once, and "scratch that" takes back the words since the last comma or full stop.
- The words stay on the clipboard in place of what it held, but out of its history; `nova dictation last` prints them again.
- Words it writes another way go in your spellings (`nova dictation vocab`), a line each: `"hyper land" = "Hyprland"`.
- It records from your input in Settings → Sound, but not from Bluetooth headphones' microphone while they play music: that would switch them to a call, with a gap in the music and then a call's sound. It takes the computer's own microphone then, and the headphones keep playing as they were. With the lid closed, it passes over the computer's own microphone, muffled under the lid, for any other. **Settings → Dictation → Microphone** picks one for dictation alone; `nova dictation microphone` lists them.
- It does use the headphones' microphone during a call, as the call does. It also uses it when you choose it, and with the lid closed when it is the only other microphone: their music then pauses while you dictate, and the microphone hears you only after a second or two. The pill says "Getting HD 450SE ready…" (your headphones' name) until it does; start speaking once the wave shows.
- A microphone that stops while you dictate (unplugged, or its headphones turned off) ends the dictation there: what you said until then is pasted, and the pill says so. A muted one is said by its name; **Unmute** in Settings → Dictation unmutes it.

### Calculator and Quick Look

- **Calculator**: in the menu, on a keyboard's Calculator key, or `nova calculator [sum]`. Basic or scientific, with the last 100 sums.
- **Quick Look**: Space on a file in Files shows it in a window of its own: a picture, a PDF's first page, a video's first frame, the start of a text. The arrows go to the next file, Return opens it, Space or Esc closes.

### Screenshots and the clipboard

- **Print** freezes the screen: click a window, or drag a region. Return takes the window under the pointer, Ctrl+Return the whole screen, Esc gives up.
- **Alt+Print** records the screen; again to stop. **Super+Print** picks a color.
- **Super+C, V and X** copy, paste and cut in any window, a terminal too. **Super+Ctrl+V** brings back something copied earlier.

### The terminal

Super+Return opens foot, with bash.

- **The prompt** is the folder: `~/Projects $`. A long one keeps its last three folders: `~/.../shell/plugins/settings $` (`PROMPT_DIRTRIM=0` in `~/.bashrc` shows it whole). In a git repository it adds the branch (or the commit, when none is checked out) and git's marks, `*` changed, `+` staged, `%` new files: `~/Projects/nova main *+ $`. After a command that failed it shows its status, `exit 1`, `cancelled` after Ctrl+C, or `stopped` after Ctrl+Z (`fg` takes it up again), and after one that took 5 seconds or more, how long, `took 12s` (`NOVA_PROMPT_LONG=10` in `~/.bashrc` makes that 10). Both are in the theme's muted colour, so that a failure is said quietly: nothing in the prompt is red.
- **The Up and Down arrows** find the earlier commands that start with what you have typed; on an empty line they go through the history as before. Ctrl+R searches it. A command is in the history as soon as it starts, so a terminal opened meanwhile finds it.
- **Tab** ignores case, lists the choices at the first press when there are several, and marks each: `/` a folder, `*` a program, `@` a link. A small typo in a folder's name is put right, by Tab and by `cd`.
- **A slow repository** (a very large one, or one on a network share): after two prompts that took over half a second to find its changes, the prompt stops marking them there and says so. `git config bash.showDirtyState false` keeps `*` and `+` off in it for good, `git config bash.showUntrackedFiles false` the `%`.
- **A repository from somebody else** (unpacked from an archive, on a stick): the prompt runs nothing that the repository's own settings name, and fetches nothing. Where those settings name a program for git to run on the files (a filter), the prompt shows the branch without marks there, and says so once.
- Nova's settings for bash are in `/usr/share/nova/default/bash/bashrc`, which your `~/.bashrc` reads first: what you add below that wins, and updates improve the rest. An update brings a `~/.bashrc` that is still the one Nova gave you to the new one. One you changed is kept: put this line at its top, and take out a `PS1` of your own to have Nova's prompt.

```bash
[[ -r /usr/share/nova/default/bash/bashrc ]] && . /usr/share/nova/default/bash/bashrc
```

### Caffeine

Caffeine keeps the screen on: no lock, and on a laptop a closed lid only turns the panel off. Super+Ctrl+I, the menu's Toggle, or `nova caffeine toggle` (`on`, `off`; alone, it says whether it is on). It lasts until you turn it off or log out, and on battery until the battery is down to 10%.

### Night light

A warmer screen for the evening: Super+Ctrl+N or the menu's Toggle. Settings → Displays turns it on from sunset to sunrise (reckoned on the computer, from the time zone's city or the weather's place) or at set hours, and sets its warmth. `nova nightlight schedule sunset`, or `nova nightlight schedule 22:00 07:00`, does the same, and `nova nightlight warmth 3400` sets the warmth, from 2500 K, the warmest, to 5500 K.

### Do Not Disturb

Notifications go to the history (Super+Shift+Alt+comma) instead of the screen. Super+Ctrl+comma or the menu's Toggle; Settings → Notifications, or `nova notification schedule 22:00 07:00`, holds it at set hours every day. An urgent notification a script sends (`notify-send -u critical`) still shows; an app's waits in the history like the rest.

### Lock and screen off

After five minutes unused the screen locks, with nothing before it. Settings → Lock Screen changes the time, or sets Never; so does `nova idle lock 10` (or `never`). With Never the screen also stays on until you lock it, as it turns off only on the lock screen; Settings says so under the choice. An app that asks to keep the screen awake (a video call, a film) holds the lock off.

A display plugged in while the screen is locked shows the lock screen too, never your desktop.

On the lock screen the screen turns off five minutes after the lock or the last key when the computer is plugged in, and one minute after on battery; a key or the mouse lights it again. That is the same for every lock: at start, with Super+Ctrl+L, the lid and after the time unused. Settings → Lock Screen sets the two times, or Never; so does `nova idle screen-off plugged-in 10` (or `battery 2`, or `plugged-in never`).

### Printing

Settings → Printers. A modern USB or network printer needs no setting up; an older one is added with Add Printer. A printer out of paper or ink says so in a notification while it prints.

### Sound on a display or a dock

Plug in a monitor with speakers or a USB headset while the sound plays on the computer's own speakers, and the sound moves to it; unplug it, and the sound goes back to the output before it. Sound on headphones, Bluetooth, a USB headset or another monitor stays there. While the output you picked is away, such as Bluetooth headphones turned off, the speakers only stand in for it: a new output plugged in meanwhile takes nothing, and the sound goes back to the headphones as they come back. A dock's own sound, a USB speaker or DAC, and a USB headset that does not call itself one, get the sound once you pick them in Settings → Sound, and again each time they are plugged in.

A monitor's sound follows on NVIDIA's and AMD's graphics, and on Intel's where the laptop's sound runs through SOF with a UCM profile, as on most laptops since 2019. On an older Intel laptop a monitor's sound is another profile of the laptop's own sound card, which Nova does not switch: `pactl set-card-profile` sets it, with the card and the profile `pactl list cards` names (`output:hdmi-stereo`). A monitor that never tells the computer its name does not take the sound by itself either; pick it in Settings → Sound. Pick another output in Settings → Sound while it is plugged in, and that choice stays: plugged in again, it gets the sound only if you pick it again. Another monitor on the same port counts as new. To turn this off, put `wireplumber.profiles = { main = { hooks.nova.new-output = disabled } }` in a file in `~/.config/wireplumber/wireplumber.conf.d/`.

## Apps that come with Nova

| App | For |
|---|---|
| Chrome | the web, its toolbar in the theme's color (installed once the computer is online) |
| Files (Nautilus) | files, phones, cameras, network shares |
| foot | the terminal |
| Text Editor | text files, and the code and settings files you open to read (VS Code, from the App Center, opens them where Text Editor is gone) |
| Loupe, mpv | photos; video and music |
| btop | Activity: what is running (Super+Ctrl+T) |

- Settings → Default Apps changes the browser, the editor and the terminal. The editor, which opens a copied text and the dictation's word list, is Text Editor until a code editor is installed, and then the first one (VS Code, Cursor, Zed, Sublime Text) until you pick one.
- **Chrome blocks ads and trackers on websites** with Nova Ad Block: Chrome's own blocking engine, with the rules of EasyList, EasyPrivacy and EasyList Italy, and the lists' own rules for hiding what is left of ads: the boxes that held them, and sponsored posts on the sites the lists know best. It runs no script in pages and sends nothing anywhere; new lists come with Nova's updates. Chrome's one warning for it, in `chrome://extensions` → Nova Ad Block → Details, is "Read and change all your data on all websites": it sees the address of every page and of what it blocks there, to count it and to know the page's site, and keeps only each page's count, until Chrome quits, and the sites you turn it off for. Its star in Chrome's toolbar opens a menu that says how many ads and trackers were blocked on the page, measures how much faster the page loads with blocking, and turns the blocker off for that site: click the switch beside the site's name, and the page reloads with its ads, those in its frames too; the star turns hollow there. Where another site's page shows that site in a frame, the frame stays blocked. The same switch turns it on again. It is on in every profile, and `chrome://extensions` turns it off everywhere. YouTube's ads are not its aim. In Incognito it is off until you allow it there: `chrome://extensions` → Nova Ad Block → Details → Allow in Incognito.
- **Chrome's first start** asks for Google's terms of service, in a small window in the middle of the screen, and in the European Union (Italy too) for a search engine, a choice the law has Chrome ask and Nova leaves to you. Nova has answered the rest: no usage statistics or crash reports go to Google, Chrome never asks to be the default browser (Settings → Default Apps picks it), and it shows no promotional pages. Chrome's menu says it is managed by your organization: that is these answers, the ad blocker and the toolbar's color, set in `/etc/opt/chrome/policies/managed`, where an edit is kept across updates.
- The [App Center](apps.md) installs the rest, VS Code too.
- Claude Code and Codex, the coding agents, are listed in `~/.config/mise/config.toml`: `mise install` in a terminal sets them up.
- A crashed app is said in a notification, with Reopen.
- A variable your login profile sets (`~/.bash_profile`, `~/.profile`) holds for the whole desktop from the next login. So does a token or a password exported there: every app can read it, so keep those in the file the tool that needs them reads.

## Keyboard and languages

- **Caps Lock** is Caps Lock, as on any other keyboard. A Compose key, for letters a layout lacks, is one line in `~/.config/hypr/input.lua`.
- **Layouts**: Settings → Keyboard & Mouse adds up to four and the keys that switch them. A layout without Latin letters comes second to US, so shortcuts keep working.
- The login screen types in the layout chosen at install; the lock screen in the one in use.
- Nova's own menus and settings are in English. Other apps, such as Chrome, use the language set in Settings → Language & Region (`nova locale language it_IT.UTF-8`). The region there sets how they write dates, times, numbers, money and units, with an example of each. Both are yours alone, in `~/.config/locale.conf`; a language this computer has not used yet is added as you pick it. Apps you open from then on use the new choice; log out to have it everywhere.
- Chinese, Japanese and Korean text needs `sudo pacman -S noto-fonts-cjk`, and has no input method yet.

## Date and time

- Settings → Date & Time sets the time over the network, or by hand with that off (`nova time network off`, `nova time set 2026-12-03 22:40`, which asks for your password).
- The time zone comes from a list (`nova time zone Europe/Rome`, or Update → Timezone in the menu), or, once you turn it on, from the weather's place: where you set the weather, at once, or the town your internet address is in (on a VPN, where the VPN comes out), once two of the weather's refreshes in a row, a quarter of an hour apart (half an hour on battery), find the same time zone. It needs the weather in the menu bar and an administrator's account, used at the computer, as it changes the zone with no password asked; it says so in a notification when it changes the zone, and asks nothing of anyone the weather does not ask already.
- 24-hour time and the date in the menu bar are the clock's format (`nova bar set nova.clock format "h:mm AP"`); for a format without hours the clock keeps the choice itself (`nova bar set nova.clock hours 12 --json`). The calendar, Night Light's and Do Not Disturb's hours, Battery's and Screen Time's charts, the file picker, the clipboard's pictures, Super+Ctrl+Alt+T's notification and the mobile data's messages follow it. A right click on the clock changes its format, never its hours.

More: [power and battery](power.md).
