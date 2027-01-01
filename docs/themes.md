# Themes

One theme colours everything: the bar, the menu, the lock screen, the terminal, your apps, your browser and your editor.

<img src="images/themes.jpg" alt="Settings at Appearance in four themes: Adaptive, Tokyo Night, Catppuccin Latte and Gruvbox" width="100%">

Pick one in Settings → Appearance, with Super+Shift+Ctrl+Space, or in a terminal:

```sh
nova theme list        # the themes there are
nova theme set nord    # use one
```

There are twelve: Adaptive, Catppuccin, Catppuccin Latte, Everforest, Flexoki Light, Gruvbox, Kanagawa, Miasma, Nord, Rosé Pine, Tokyo Night and White.

Most apps change while they are open. A few take the new colours only when you open them again. In KDE or GNOME on the same computer, everything keeps the look it has there.

## Adaptive

The Adaptive theme takes its colours from your wallpaper, and changes with it. A pale picture gives a light theme and a dark one a dark theme. Settings → Appearance keeps it light or dark if you prefer.

## Wallpapers

Each theme comes with wallpapers of its own. Settings → Appearance shows them all, and **Add Pictures…** adds yours. Super+Ctrl+Space opens the picker on its own. In a terminal:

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
nova theme wallpaper ~/.config/nova/themes/my-theme/colors.toml ~/Pictures/Wallpapers/my-theme.jpg 2560x1600
```

A theme can also bring files that are programs, such as `hyprland.lua`. A `colors.toml` alone is always safe; install the rest only from people you trust.

## Fonts and sizes

Settings → Appearance has the font, and the size of text everywhere. `nova font set "<name>"` and `nova display text size <pixels>` do the same.
