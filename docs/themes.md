# Themes and backgrounds

One theme colors the whole desktop at once. Pick one, let the adaptive theme take its colors from your photo, or make your own.

<img src="images/themes.jpg" alt="Settings at Appearance, with its themes, beside the corner of a terminal, in four themes, each over its own wallpaper: adaptive, Tokyo Night, Catppuccin Latte with light windows, and Gruvbox" width="100%">

## Choosing a theme

Settings → Appearance, the menu's Style → Theme, Super+Shift+Ctrl+Space, or a terminal:

```sh
nova theme list          # the themes installed
nova theme set nord      # use one
nova theme current       # the one in use
```

Nova has twelve: `adaptive`, `catppuccin` (the one a new install starts with), `catppuccin-latte`, `everforest`, `flexoki-light`, `gruvbox`, `kanagawa`, `miasma`, `nord`, `rose-pine`, `tokyo-night` and `white`. Each comes with its own wallpaper.

A theme reaches, at once:

- the shell: bar, menu, panels, notifications, lock screen, and the login screen;
- Hyprland's window borders, and foot with its open windows;
- GTK 4, libadwaita, GTK 3 and Qt apps, light or dark, and Flatpak apps the same way;
- Chrome, VS Code, T3 Code, btop and Claude Code (T3 Code is set back to Nova's theme at each change, even after you picked another in it);
- the folder icons, in the theme's accent.

The pointer is Nova's own cursor in every theme and app, on the lock and login screens too. For another, install it (in `~/.local/share/icons`, or for everyone), write `~/.local/share/icons/default/index.theme` with the lines `[Icon Theme]` and `Inherits=<name>` (or export `XCURSOR_THEME=<name>` in your login profile), and log in again (the login screen keeps Nova's). Not in your Hyprland files nor with `gsettings`: the session names the cursor before your Hyprland files are read, and sets GSettings' as it starts. The boot menu keeps its own colors.

Open GTK 4 apps follow light and dark at once and take the new colors when opened again; open GTK 3 and Qt apps keep the old theme until they are opened again. Apps that draw themselves (Electron, Flutter, Java) follow light or dark at most.

For CSS of your own, replace the link `~/.config/gtk-4.0/gtk.css` (or `gtk-3.0`) with a file that starts with `@import url("nova.css");`.

## The adaptive theme

The adaptive theme takes its colors from your background, and changes with it.

- The photo gives the tint of surfaces and text, the accent, the border and how vivid the terminal's colors are; the lightness of each color comes from its role, so text always reads.
- A pale photo gives a light theme. Settings → Appearance → **Adaptive theme** keeps it Dark or Light whatever the photo; Auto follows the photo again.

```sh
nova theme adaptive dark         # keep it dark; auto follows the photo again
nova theme palette photo.jpg     # the palette a photo would give, changing nothing
```

## Backgrounds

Every theme has three of Nova's own wallpapers, drawn in its colors: a row of upright capsules of thick glass, the theme's colors going from one end of the row to the other.

- **The theme's own** (`<theme>.jpg`): five wide capsules, each a step higher than the one on its left, lit from the upper right. A theme shows it until you pick another picture.
- **Wave** (`<theme>+wave.jpg`): seven narrower capsules in a gentle wave, lit from the upper left.
- **Depth** (`<theme>+depth.jpg`): five capsules apart, seen from one end of the row, the nearest the largest, lit from above.

On a dark theme each capsule glows from inside, pale at its very top, then in its color down to a little below its middle, and dark, clear glass under that, lit only by its rim and a few soft caustics at its foot; its rim is a crisp line in its color, white where it faces the light. On a light theme the ground shows through the tinted glass, and each casts a soft shadow.

Nova's wallpapers come at 3840x2400, and the shell shows a picture scaled to fill your screen and cropped to its shape: the row stays whole, clear of the bar, on screens from 4:3 to 21:9. On such a screen up to 3840 pixels wide (1080p, 1440p, 4K) it is shown as it is, scaled down smoothly at your screen's own pixels, which is as sharp as it gets. When one of them is the background and a screen needs more pixels (5K, 6K, 8K, a 5120x1440 ultrawide) or has another shape (wider than 21:9, or turned on its side), it is drawn again for your screens in the background, at the lowest priority, and shown in its place a moment later, so it stays sharp on any screen; until then they show the closest picture there is, the installed one or one drawn before for other screens. You never wait for it, and nothing moves: the row is as large and where it was, only sharper. On a screen wider than 21:9, or turned on its side, the copy draws the row smaller, so that it is whole. With several screens it is drawn as large as the screen that needs the most pixels needs, up to 7680x4800 (an 8K screen with a 16:10 one beside it): the shell shows one picture on all of them, each scaled to fill it and cropped to its own shape, and each shows the row as it would alone. Larger screens get a copy that large, scaled up a little. Plugging a screen in or taking one away, or changing one's resolution or turning it in Settings, draws it again when the screens need it. The copies are kept in `~/.local/state/nova/wallpapers`, the one in use for each of Nova's wallpapers and, until the next is shown, the one before it and the last drawn for other screens; emptying that folder does no harm. `nova theme sharpen` draws it for the screens as they are, if it is not drawn already, and says what it does.

- **Settings → Appearance** shows the backgrounds in even grids. **Background** has the theme's own, large: the wordmark and its three wallpapers (its own, wave, depth). **Nova** has all of Nova's wallpapers, each theme's three together in the order of the themes, two themes to a row; the order stays the same when you change the theme. **Your Pictures** has yours. Click one to use it; the one in use has a ring round it. **Add Pictures…** under your pictures copies pictures into `~/Pictures/Wallpapers` from anywhere and uses the first.
- **Set as Background** in Files, the image viewer or any other app does the same: the picture is copied into `~/Pictures/Wallpapers` and becomes the background. Every time, a card first says which app asks, the folder the picture is in and its name, and nothing is set unless you say yes. An app can name any picture you can read, such as a scan in Documents or another app's files, so the card says where it really is. No, closing the card, or leaving it for two minutes sets nothing. Only a picture is copied (a JPEG, PNG, GIF, WebP or SVG, up to 256 MB), never through a link (a linked file, a linked folder on the way to it, or a Wallpapers folder that is a link), and no file is written over.
- **Super+Ctrl+Space**, the menu's Style → Background, or a double click on the desktop opens the background picker, with the same pictures side by side.

```sh
nova theme bg add --set ~/Downloads/sea.jpg   # copy it into ~/Pictures/Wallpapers and use it
nova theme bg set ~/photo.jpg                 # use a picture where it is
nova theme bg next                            # the next one
nova theme bg list                            # all of them
```

Each theme remembers its own pick. A photo you pick is used by every theme that has no pick of its own; picking one of the theme's three wallpapers lets every theme show its own again. Nova's wallpapers are in `/usr/share/nova/wallpapers`, in a package of their own (`nova-wallpapers`), which an update downloads only when they change, and an update never touches your pictures. If the picture in use is deleted, the theme shows its own again at the next login. Pictures in `~/.config/nova/backgrounds/` (every theme) and `~/.config/nova/backgrounds/<theme>/` (that theme alone) are offered too.

The lock screen shows the background, blurred; it has no picture of its own, so an app that asks to set only the lock screen's is told no. The login screen shows it too, from a copy every user can read, so a background reached through a link an app could have made shows there as a flat colour: a link inside `~/Pictures` (a linked picture, or a `Wallpapers` that is a link) is not followed for it, nor is one in another folder of yours that apps may be given. Links are followed where an app with ordinary access can't make one: `~/Pictures` itself a link to a data drive, links in `~/.config` (a dotfile manager's), and the system's own. A Flatpak given `home` or `xdg-config` can make links in `~` and `~/.config` too, but such an app already has your account: it can add a program that starts at every login.

## A see-through bar

The bar is see-through by default. Settings → Menu Bar → **Transparent**, the menu's Style → **Transparent Menu Bar**, or `nova bar transparent toggle`. Over a bright or busy photo, a soft shade sits behind the bar's text so it stays readable.

The terminal is a little see-through too. For a solid one, add to `~/.config/foot/foot.ini`:

```ini
[colors-dark]
alpha=1.0
```

Super+Backspace makes any other window solid, or see-through again.

## Font and text size

- **Font**: Settings → Appearance → Font picks the monospace font of the bar, menu, terminals and code (`nova font list`, `nova font set "<family>"`).
- **Text size**: Settings → Appearance → Text size, 9 to 20 px, everywhere (`nova display text size <px>`).

## Window borders

Each window has a border in the theme's colours: the accent, or the theme's own gradient, round the window in use, and a quieter one round the others. Settings → Appearance → **Window borders** turns it off for every window, tiled or floating, Nova's own (Settings, the Calendar) too; it is on at first. The gaps between windows and their rounded corners stay as they are, and so do the frames of the shell's panels, menus, pop-ups and notifications, which the shell draws itself. A theme change keeps your choice.

No gaps between windows (Super+Shift+Backspace, or the menu's Toggle → Window Gaps) takes the borders away too, and the corners, whatever the switch says: Settings says so under it.

## Making a theme

A theme is a folder with a `colors.toml` of `key = "value"` color lines. Nova's are in `/usr/share/nova/themes/`; a folder in `~/.config/nova/themes/` is yours, named in lowercase letters, digits, `.`, `_` and `-`, 128 characters at most. Every value is a `#rrggbb` color but `mode` (`light` or `dark`), `adaptive`, `wallpaper` (below) and Hyprland's window borders, `hyprland_active_border` and `hyprland_inactive_border`, which may be a gradient such as `"#cba6ff #12bff4 45deg"`; a line with anything else is left out, with a warning, and so is a key ending in `_strip` or `_rgb`, names templates keep for a color without its `#` and as `r,g,b`. With a new name it is a new theme; with the name of one of Nova's it replaces that theme's files one by one.

```sh
mkdir -p ~/.config/nova/themes
cp -r /usr/share/nova/themes/nord ~/.config/nova/themes/my-theme
nova theme set my-theme      # again after each edit of its colors.toml
```

Nova's wallpaper takes the colors its `wallpaper` line names, palette keys or `#rrggbb` colors from left to right (`wallpaper = "cyan blue accent magenta"` when there is none). On a dark background each glass glows as vivid as the palette is: a palette of light, clear colors as colorful as the screen allows, a muted one (dark shades, greyish colors) no more colorful than its own colors, where its glass overlaps too, so it reads muted. On a light background the glass is tinted in full color, as the light through it pales it. A grey stays grey, as clear or smoked glass. To draw it for your theme, at your screen's size:

```sh
nova theme wallpaper ~/.config/nova/themes/my-theme/colors.toml ~/Pictures/Wallpapers/my-theme.jpg 2560x1600
```

A `.jpg` is saved as Nova's own are, at quality 95 (97 on a light ground) with its colors at full resolution; a `.png` is lossless and about ten times larger.

A theme may also bring files ready-made: `shell.toml` for the shell's look, `icons.theme` for an icon set, `backgrounds/`, or an app's own file (`foot.ini`, `hyprland.lua`) used instead of the one Nova renders. Each must be a file of the theme's own, not a link, which is left out with a warning. Only `colors.toml` may be a link (as a dotfile manager such as home-manager or stow makes it): its colors are read through it, and a link to no file is left out with a warning. The login screen shows the theme's colors in Nova's own look, without its `shell.toml`. Templates of your own go in `~/.config/nova/templates/<file>.tpl`; a session starts with `nova theme refresh`, which renders the theme again when a template or a theme file changed since it was set, and you can run it yourself after editing one. `nova theme color <key>` prints one color of the theme in use, `nova theme color --all` all of them.

The terminal's sixteen colors are the palette's. Its color 8, the quiet text the prompt's `exit 1` and `took 12s` are in, is `muted`, made only as much lighter, where it is lighter than `background`, or darker, where it is darker, as it takes to read at 4.5:1 on `background`; its hue stays. That is WCAG's ratio for text, not the 3:1 for large text, because the terminal's background is a little see-through: over a mid-grey wallpaper, 4.5:1 on the solid color is about 3.8:1. `muted` itself is used as written everywhere else.

**A theme with more than a palette is a program**: Hyprland runs its `hyprland.lua`, and a `foot.ini` can set the terminal's shell. A palette alone is safe, since its values may hold only colors. Install themes only from people you trust.
