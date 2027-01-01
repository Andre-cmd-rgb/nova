# shellcheck shell=bash
# Which of the tray's icons is <id> <title>, asked of the apps themselves, for
# click.sh and folder.sh. The title is the icon's own or, where it has none,
# its tooltip's: the icons of all Chromium's apps have one id, and no title.

item=org.kde.StatusNotifierItem

# Properties as JSON, one a line: <service> <path> <interface> <name>...
ask() { timeout 2 busctl --user --json=short get-property "$@" 2>/dev/null; }

# The icon's name and path on the bus. All are asked at once: an app that
# hangs holds up none on another.
found() { # id title
  exec 2>/dev/null
  local service name path wanted watcher=org.kde.StatusNotifierWatcher
  wanted=$(printf '%s\n%s' "$1" "$2") # as it comes below: less an empty title's line
  while read -r service; do
    name=${service%%/*} path=/${service#*/}
    [[ $service == */* ]] || path=/StatusNotifierItem
    { [[ $(ask "$name" "$path" "$item" Id Title ToolTip |
      jq -rs '.[0].data, ((.[1].data // "" | select(. != "")) // .[2].data[2] // "")') != "$wanted" ]] || echo "$name $path"; } &
  done < <(ask "$watcher" /StatusNotifierWatcher "$watcher" RegisteredStatusNotifierItems | jq -r '.data[]')
  wait
}
