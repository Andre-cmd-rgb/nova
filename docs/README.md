# Nova's documentation

New to Nova, or to a tiling desktop? Read [Installing Nova](install.md), then the first part of [Using Nova](using.md). Everything else is here when you need it.

## Using Nova

| Page | For |
|---|---|
| [Installing Nova](install.md) | the USB stick, the installer's questions, encryption, a portable Nova |
| [Using Nova](using.md) | the first minutes, the menu, the bar, Settings, and the everyday parts of the desktop |
| [Keys and commands](keys.md) | every key, and the `nova` command's groups |
| [Updates and going back](updates.md) | updates, release candidates, snapshots, when something goes wrong |
| [The App Center](apps.md) | installing, updating and removing apps, where they come from, games |
| [Themes and backgrounds](themes.md) | themes, the adaptive theme, backgrounds, fonts, a theme of your own |
| [Hardware support](hardware.md) | what Nova runs on, what a laptop gets, tuned devices |
| [Power and battery](power.md) | power modes, sleep and how each one went, the discrete GPU, the undervolt |
| [Patches](patches.md) | fixes for one computer's faults, kept across reinstalls |

## Working on Nova

| Page | For |
|---|---|
| [Architecture](ARCHITECTURE.md) | the contract every component follows: where things install, names, the session, the theme, power, packaging, the code rules |
| [The shell](../src/shell/README.md) and [its plugins](../src/shell/plugins/README.md) | the bar, the panels, the lock screen, and writing a plugin |
| [The power governor](../src/power/README.md) | `nova power`'s code, tunables, tiers and fans |
| [The App Center](../src/apps/README.md) | how it is built and tested |
| [Hardware profiles](hardware/README.md) | the profiles tree, what a profile can hold, adding one, and a computer owner's own |
| [ThinkPad P1 Gen 4i](hardware/thinkpad-p1-gen4i.md) | the numbered facts measured on it, which the code cites |
| [ThinkPad X13 Gen 4 (AMD)](hardware/thinkpad-x13-gen4-amd.md) | its profile, what is known of it with sources, and what to try on one |
| [Performance](performance.md) | the desktop kept responsive under a build: what Nova sets, measured, and what was taken from CachyOS and what was not |
| [Packaging](packaging.md) | the packages Nova builds, and keeping each up to date |
| [Releasing](releasing.md) | versions, the signing key, the package bucket, the two-week cycle |

The user pages are also [the site's](https://andre-cmd-rgb.github.io/nova/docs/): `tools/build-site` renders them into the site's look and fails on a link, a heading, a wallpaper of the site with no palette or copy, or a picture that leads nowhere. A new user page goes into one of the groups at the top of `tools/build-site`. The pictures in `images/` and `site/images/` are real unretouched screenshots taken of the shell itself by `tools/screenshots` over Nova's own wallpapers, as `make install-wallpapers` draws them; a notification in one is one Nova sends, sent by the code that sends it. The landing page's pictures of Nova follow the wallpaper picked, one of those `site/wallpapers/list` names: each scene is shot in each wallpaper's adaptive theme over a black background and a white one, from which the tool takes apart Nova's windows and bar and how much of the background shows through them (`site/images/looks/<look>/<scene>.webp`), and the page lays that layer over its own copy of the wallpaper. On a new tree, `tools/screenshots --root <a make install install-wallpapers tree> --wallpapers site/wallpapers` retakes every one of them, with each wallpaper's copies and palette; its header has the whole command.
