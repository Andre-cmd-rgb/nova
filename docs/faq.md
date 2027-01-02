# Questions

**Will it change my KDE desktop?**
No. Nova runs only when you choose it on the login screen. KDE starts as it did, with its own look, its own keys and its own default apps.

**Do I need KDE, or another desktop, first?**
No. CachyOS without a desktop is enough, and Nova can be [there from the first start](install.md).

**How do I go back to KDE?**
Press Super+Esc, log out, and choose Plasma on the login screen.

**How do I take Nova off?**
Run `nova remove`. It shows what goes before it does anything, puts back every file it changed, and leaves your own files and apps alone. Your settings and your calendars in Nova stay, unless you add `--purge`.

**Which computers does it run on?**
Those that run [CachyOS](https://cachyos.org) with a graphics card that Hyprland supports: AMD and Intel work well, recent NVIDIA cards too. It is not made for other distributions.

**Can I use my own Hyprland settings?**
Yes, in `~/.config/nova/hypr`. Nova does not read `~/.config/hypr`, so a Hyprland you set up yourself stays as it is, and is still on the login screen.

**I made a mistake in a settings file, and now it is broken.**
Press Ctrl+Alt+F3, log in, and move the file out of `~/.config/nova/hypr`. Then press Ctrl+Alt+F1 or F2 to go back.

**How do I get back the start that CachyOS has?**
It goes with the login screen: `nova login off` brings back both, `nova login on` is Nova's again.

**Who updates my system?**
CachyOS does. Nova is one more package in it. Where CachyOS was installed on Btrfs with Limine or GRUB, it keeps a snapshot from before each update, which you can start from the boot menu if an update goes wrong. With Nova's login screen that menu stays hidden if CachyOS is the only system on the computer: press the down arrow a few times as soon as the maker's logo appears, and it shows. CachyOS's own update icon and its welcome window stay out of Nova, which has both itself; in KDE they are as they were.

**Does it send anything anywhere?**
No. There are no statistics, and there is no account to make. The weather, the App Center, updates and a sum about money ask their servers for what they show, and a calendar account you add syncs with its own. A time zone that sets itself, which is off at first, asks where your internet address is.

**Why are there no window buttons and no dock?**
Because the keys are faster, and the windows need the room. Super+W closes a window, Super+T floats it, and Super+Space finds the next app.

**Something is wrong. What now?**
Run `nova doctor` first. If that does not help, [open an issue](https://github.com/Andre-cmd-rgb/nova/issues) and say what you did and what you saw. `nova report` makes a file that helps, with names and addresses taken out.
