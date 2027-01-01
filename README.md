# Nova

<img src="docs/images/desktop.jpg" alt="The Nova desktop: three terminals tiled side by side over a wallpaper of glowing glass, with a thin bar along the top" width="100%">

Nova is a desktop for [CachyOS](https://cachyos.org): windows that tile by themselves, one key that finds anything, and one look for every app. It installs beside the desktop you have, and comes off again as if it had never been there.

## Install

```sh
curl -fsSL https://andre-cmd-rgb.github.io/nova/install | bash
```

It says what it will do and asks before it starts. Then log out and choose Nova on the login screen.

A new computer can have Nova from its first start, with no other desktop: [Installing Nova](docs/install.md) has the four steps.

## What you get

- **One key.** Super+Space opens the menu: type an app, a setting or a sum.
- **Windows that tile.** Each new one takes its share of the screen. Super+T lets one float.
- **One look.** Twelve themes, one of them made from your wallpaper, for the bar, the terminal and your apps at once.
- **Apps that belong.** Settings, an App Center, a Calendar that syncs, and a Calculator.
- **Quiet.** Nova does no work while nothing changes, and your battery notices.

## What it leaves alone

- KDE, GNOME and other desktops on the computer work as before, with their own look and settings.
- CachyOS keeps the kernel, the drivers, the network and the updates.
- Your files stay yours. Where Nova has to change one, it keeps the original and puts it back.

## Remove

```sh
nova remove
```

It takes off everything Nova brought. Your settings and your calendars in Nova stay in case you come back; `nova remove --purge` deletes them too.

## Read more

[Installing](docs/install.md) · [Using Nova](docs/using.md) · [Keys](docs/keys.md) · [Themes](docs/themes.md) · [Apps](docs/apps.md) · [Questions](docs/faq.md) · [Contributing](docs/contributing.md)

Nova is free software under the [MIT license](LICENSE). What it is made from is in [NOTICE](NOTICE).
