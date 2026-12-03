# Themes and backgrounds

One theme colors the whole desktop at once. Pick one, let the adaptive theme take its colors from your photo, or make your own.

<img src="images/themes.jpg" alt="Settings at Appearance, with its themes, beside the corner of a terminal, in four themes over four photos: adaptive, Tokyo Night, Catppuccin Latte with light windows, and Gruvbox" width="100%">

## Choosing a theme

Settings → Appearance, the menu's Style → Theme, Super+Shift+Ctrl+Space, or a terminal:

```sh
nova theme list          # the themes installed
nova theme set nord      # use one
nova theme current       # the one in use
```

Nova has twelve: `adaptive`, `catppuccin`, `catppuccin-latte`, `everforest`, `flexoki-light`, `gruvbox`, `kanagawa`, `miasma`, `nord`, `rose-pine`, `tokyo-night` and `white` (the one a new install starts with). Each comes with its own wallpaper.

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

Each theme offers its own backgrounds, your photos in `~/.config/nova/backgrounds/<theme>/` for that theme alone, and those in `~/.config/nova/backgrounds/` for every theme. Change it in Settings → Appearance, Super+Ctrl+Space, or:

```sh
nova theme bg next             # the next one
nova theme bg set ~/photo.jpg  # this image
```

Each theme remembers its own pick.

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

A theme is a folder with a `colors.toml` of `key = "value"` color lines. Nova's are in `/usr/share/nova/themes/`; a folder in `~/.config/nova/themes/` is yours. With a new name it is a new theme; with the name of one of Nova's it replaces that theme's files one by one.

```sh
mkdir -p ~/.config/nova/themes
cp -r /usr/share/nova/themes/nord ~/.config/nova/themes/my-theme
nova theme set my-theme      # again after each edit of its colors.toml
```

Nova's wallpaper takes the colors its `wallpaper` line names, palette keys or `#rrggbb` colors from left to right (`wallpaper = "cyan blue accent magenta"` when there is none). To draw it for your theme:

```sh
nova theme wallpaper ~/.config/nova/themes/my-theme/colors.toml ~/Pictures/Wallpapers/my-theme.png
```

A theme may also bring files ready-made: `shell.toml` for the shell's look, `icons.theme` for an icon set, `backgrounds/`, or an app's own file (`foot.ini`, `hyprland.lua`) used instead of the one Nova renders. Templates of your own go in `~/.config/nova/templates/<file>.tpl`; a session starts with `nova theme refresh`, which renders the theme again when a template or a theme file changed since it was set, and you can run it yourself after editing one. `nova theme color <key>` prints one color of the theme in use, `nova theme color --all` all of them.

The terminal's sixteen colors are the palette's. Its color 8, the quiet text the prompt's `exit 1` and `took 12s` are in, is `muted`, made only as much lighter, where it is lighter than `background`, or darker, where it is darker, as it takes to read at 4.5:1 on `background`; its hue stays. That is WCAG's ratio for text, not the 3:1 for large text, because the terminal's background is a little see-through: over a mid-grey wallpaper, 4.5:1 on the solid color is about 3.8:1. `muted` itself is used as written everywhere else.

**A theme with more than a palette is a program**: Hyprland runs its `hyprland.lua`, and a `foot.ini` can set the terminal's shell. A palette alone is safe, since its values may hold only colors. Install themes only from people you trust.
