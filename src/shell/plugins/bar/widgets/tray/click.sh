#!/bin/bash
# Clicks the tray icon <id> <title>, and says how that went, which
# Quickshell's own activate() does not: 0, the app took it; 1, it knows no
# click (libappindicator's have none) and is to have its menu opened; 2, there
# is no such icon.
#
#   click.sh <id> <title>

ask() { timeout 2 busctl --user --json=short get-property "$@" 2>/dev/null | jq -r '.data | if type == "array" then .[] else . end'; }
item=org.kde.StatusNotifierItem watcher=org.kde.StatusNotifierWatcher

wanted=$(printf '%s\n%s' "$1" "$2") # as ask() gives them: less an empty title's line
while read -r service; do
  name=${service%%/*} path=/${service#*/}
  [[ $service == */* ]] || path=/StatusNotifierItem
  [[ $(ask "$name" "$path" "$item" Id Title) == "$wanted" ]] || continue
  answer=$(dbus-send --session --print-reply --reply-timeout=2000 --dest="$name" "$path" "$item.Activate" int32:0 int32:0 2>&1)
  # An app that answers late, or with an error of its own, had the click.
  [[ $answer != *"DBus.Error.Unknown"[MIO]* ]]
  exit
done < <(ask "$watcher" /StatusNotifierWatcher "$watcher" RegisteredStatusNotifierItems)
exit 2
