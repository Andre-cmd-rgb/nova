# Themes

One theme colours everything: the bar, the menu, the lock screen, the terminal, your apps, Firefox, VS Code and Zed.

<img src="images/themes.jpg" alt="Settings at Appearance in four themes: Adaptive, Tokyo Night, Catppuccin Latte and Gruvbox" width="100%">

Pick one in Settings → Appearance, with Super+Shift+Ctrl+Space, or in a terminal:

```sh
nova theme list        # the themes there are
nova theme set nord    # use one
```

There are twelve: Adaptive, Catppuccin, Catppuccin Latte, Everforest, Flexoki Light, Gruvbox, Kanagawa, Miasma, Nord, Rosé Pine, Tokyo Night and White.

Most apps change while they are open. A few take the new colours only when you open them again: GNOME's newer ones do, when you go from one dark theme to another.

## Accent

Every theme has an accent, the colour of switches, links, chosen rows and the border of the window you are in. Settings → Appearance has others, which stay when you change the theme. Any colour will do in a terminal:

```sh
nova theme accent "#e62d42"   # in every theme from now on
nova theme accent theme       # each theme's own again
```

Nova makes the colour lighter or darker where it would be hard to read on the theme. GNOME's newer apps take a new accent when you open them again.

## Adaptive

The Adaptive theme takes its colours from your wallpaper, and changes with it. A pale picture gives a light theme and a dark one a dark theme. Settings → Appearance keeps it light or dark if you prefer, or makes it light by day and dark by night. While you use it, the wallpaper picker shows the colours each picture would give.

## Wallpapers

Each theme comes with six, drawn in its own colours. It starts with a row of glass, and has five more:

| Wallpaper | What it is |
|---|---|
| Folds | sheets that lie over each other |
| Horizon | the edge of a world, and a star coming up behind it |
| Rings | discs stacked round one point |
| Reeds | a lamp behind ribbed glass |
| Ridges | hills in the mist, under a low sun |

Super+Ctrl+Space opens the picker: go through the pictures with the arrows, or type a name. **Add Folder…** there offers the pictures in a folder of yours. With more than one display, **This Screen** keeps a picture to the one you are on.

Settings → Appearance has them too, and **Add Pictures…** there copies yours to `~/Pictures/Wallpapers`. In a terminal:

```sh
nova theme bg add --set ~/Downloads/sea.jpg   # copy a picture to ~/Pictures/Wallpapers and use it
nova theme bg next                            # the next one
```

A theme remembers the wallpaper you picked for it.

## Your own theme

A theme is a folder with a `colors.toml`. Start from one of Nova's:

```sh
mkdir -p ~/.config/nova/themes
cp -r /usr/share/nova/themes/nord ~/.config/nova/themes/my-theme
nova theme set my-theme      # again after each change
```

Colours are written `"#rrggbb"`, and `mode` is `"light"` or `"dark"`. A wallpaper in the theme's own colours, drawn at the size of your screen:

```sh
mkdir -p ~/Pictures/Wallpapers
nova theme wallpaper ~/.config/nova/themes/my-theme/colors.toml ~/Pictures/Wallpapers/my-theme.jpg 2560x1600
```

A theme can also bring files that are programs, such as `hyprland.lua`. A `colors.toml` alone is always safe; install the rest only from people you trust.

## Fonts and sizes

Settings → Appearance has the font, and the size of text everywhere. `nova font set "<name>"` and `nova display text size <pixels>` do the same.

## Your apps in Nova and in KDE

The look of your apps is kept apart: their colours, fonts, icons, cursor and text size are Nova's in Nova, and in KDE or GNOME on the same computer everything keeps the look it has there. Everything else you set in an app is the same everywhere, and stays if you remove Nova. Only btop has a second set of settings in Nova, which starts as a copy of yours.

A terminal you have set up yourself keeps what you set there, and has the rest from Nova: this goes for Kitty, Alacritty, Ghostty and Konsole. foot reads either your file or Nova's. To have both, in KDE too, make this the first line of `~/.config/foot/foot.ini`, and take it out again before you remove Nova:

```ini
include=~/.local/state/nova/look/etc/foot/foot.ini
```

Apps from Flatpak are light or dark with the theme, and have the nearest of GNOME's accents. KDE's from Flatpak keep the colours they have in KDE.
