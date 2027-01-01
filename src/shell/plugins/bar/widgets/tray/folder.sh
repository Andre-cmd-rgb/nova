#!/bin/bash
# The name of the tray icon <id> <title>, and on the next line the folder its
# app keeps it in, if any.
#
#   folder.sh <id> <title>

# shellcheck source=src/shell/plugins/bar/widgets/tray/found.sh
. "${0%/*}/found.sh"

read -r name path < <(found "$1" "$2") || exit 1
ask "$name" "$path" "$item" IconName IconThemePath | jq -r .data
