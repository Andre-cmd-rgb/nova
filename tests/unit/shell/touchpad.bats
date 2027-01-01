#!/usr/bin/env bats

# A view that scrolls and has no TouchpadScroll (src/shell/Ui) crawls under two
# fingers and stops dead, where the rest of Nova glides.

load ../test_helper

@test "every view that scrolls follows a touchpad as the others do" {
  cd "$REPO_ROOT/src/shell"
  local file missing=()
  while read -r file; do
    case $file in
      # The pop-ups do not scroll; the people of the login screen go across, and
      # the month turns, where a screen has no room for them.
      */ToastWindow.qml | */GreeterView.qml | */MonthSheet.qml) continue ;;
    esac
    (($(grep -cE '^\s*(\w+: )?(Flickable|ListView|GridView) \{' "$file") == $(grep -cF 'TouchpadScroll {' "$file"))) || missing+=("$file")
  done < <(grep -rlE '^\s*(\w+: )?(Flickable|ListView|GridView) \{' --include='*.qml' .)
  ((${#missing[@]} == 0)) || { printf 'no TouchpadScroll for each view: %s\n' "${missing[@]}"; false; }
}
