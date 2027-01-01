# Contributing

Ideas and bug reports are welcome as [issues](https://github.com/Andre-cmd-rgb/nova/issues). Say what you did, what you expected and what you saw.

For a change to the code, read [ARCHITECTURE.md](../ARCHITECTURE.md) first. It says how Nova is put together, the rules that always hold, and how things should look.

1. Make a branch, and change one thing in it.
2. Add a test that fails without your change.
3. Push, and open a pull request. GitHub then builds and tests everything, and keeps pictures of every window (the artifacts named `shots`). Nothing has to be built on your computer.

Where things are:

| Folder | What is in it |
|---|---|
| `src/shell` | the bar, the menu, Settings and every other window (Quickshell, QML) |
| `data/hypr` | how windows behave, and the keys (Hyprland, Lua) |
| `src/cli` | the `nova` command (Bash) |
| `src/theme`, `theme` | the theme engine (Rust), the themes and wallpapers |
| `ci` | how it is tested |

After a change to the keys, run `docs/keys.sh --write`: it makes the list in [keys.md](keys.md) again. It needs `lua`, `jq` and `xkbcli`.

The website is the folder `site`. Open `site/index.html` in a browser to see it.
