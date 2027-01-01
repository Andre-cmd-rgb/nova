#!/bin/bash
# Whether the app behind the tray icon <id> <title> does anything on a click:
# exits 1 when its icon has no Activate, as libappindicator's have none, and
# the click is to open its menu. Quickshell does not say.
#
#   takes-click.sh <id> <title>

ask() { timeout 2 busctl --user --json=short "$@" 2>/dev/null; }
item=org.kde.StatusNotifierItem

while read -r service; do
  name=${service%%/*} path=/${service#*/}
  [[ $service == */* ]] || path=/StatusNotifierItem
  [[ $(ask get-property "$name" "$path" "$item" Id Title | jq -r .data) == "$1"$'\n'"$2" ]] || continue
  timeout 2 busctl --user introspect "$name" "$path" "$item" 2>/dev/null | grep '^\.Activate ' >/dev/null
  exit
done < <(ask get-property org.kde.StatusNotifierWatcher /StatusNotifierWatcher org.kde.StatusNotifierWatcher RegisteredStatusNotifierItems | jq -r '.data[]')
