#!/bin/bash
# Clicks the tray icon <id> <title>, and says how that went, which
# Quickshell's own activate() does not: 0, the app took it; 1, it knows no
# click (libappindicator's have none) and is to have its menu opened; 2, there
# is no such icon.
#
#   click.sh <id> <title>

# shellcheck source=src/shell/plugins/bar/widgets/tray/found.sh
. "${0%/*}/found.sh"

read -r name path < <(found "$1" "$2") || exit 2
answer=$(dbus-send --session --print-reply --reply-timeout=2000 --dest="$name" "$path" "$item.Activate" int32:0 int32:0 2>&1)
# An app that answers late, or with an error of its own, had the click.
[[ $answer != *"DBus.Error.Unknown"[MIO]* ]]
