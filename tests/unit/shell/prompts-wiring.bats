#!/usr/bin/env bats

# The prompts card's wiring to Qt that its QML tests cannot drive: QtTest
# has no key that repeats, and headless sway makes no window active, so
# tests/qml/prompts-keys-test.qml gives key() its repeats and keysMoved()
# the keys coming and going by hand. These pin the wiring itself, each
# failing when it goes (recheck183).

load ../test_helper

PROMPTS=$REPO_ROOT/src/shell/plugins/prompts/Prompts.qml

# Without it a Return held down as a question comes would answer it at its
# first repeat, and a Space turn a switch. The card has two key handlers,
# its own and its fields'; a new one is one more here.
@test "every key handler on the card tells key() whether the key repeats" {
  [ "$(grep -c 'Keys\.on[A-Za-z]*:' "$PROMPTS")" -eq 2 ]
  [ "$(grep -c 'root\.key([^)]' "$PROMPTS")" -eq 2 ]
  [ "$(grep -c 'root\.key(event\.key, event\.isAutoRepeat, ' "$PROMPTS")" -eq 2 ]
}

# Without it a card that came up under another overlay (the polkit card,
# the lock) would not be held anew as it gets the keys, nor one that has
# them back: the person may not have seen its question until then.
@test "the card is told as its own window gets the keys and loses them" {
  local watch
  grep -q '^ *readonly property var backing: Window\.window$' "$PROMPTS"
  # The Connections that hears the window's active change, whole.
  watch=$(awk '/Connections \{$/ {inside = 1; text = ""}
    inside {text = text $0 "\n"}
    inside && /^ *\}$/ {if (text ~ /onActiveChanged/) printf "%s", text; inside = 0}' "$PROMPTS")
  [[ $watch == *"target: frames.backing"* ]]
  [[ $watch == *"function onActiveChanged() { root.keysMoved(frames.backing.active) }"* ]]
}
