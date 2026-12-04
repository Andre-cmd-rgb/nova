#!/usr/bin/env bats

# A QML test that reads desktop entries (Quickshell's DesktopEntries, the
# menu's AppLibrary) or writes them into the scratch home says which
# Quickshell it needs. Arch's 0.3.2 never watches a folder of entries made
# after it started, as the scratch home's ~/.local/share/applications is,
# and a test that waits for one there fails on it rather than being skipped
# (menu-apps-test did, on a fresh install). So the test names Nova's patch,
# `// quickshell: desktop-entry-watch.patch`, which tests/qml/run skips it
# for on a Quickshell without, or says on a line `// on Arch's Quickshell:
# <why>` how it passes there too.

load ../test_helper

qml=$REPO_ROOT/tests/qml

teardown() { teardown_scratch; }

# The tests among <file>... that read or write desktop entries and say
# neither.
unsaid() {
  local test
  for test in "$@"; do
    grep -qE '\<(DesktopEntries|AppLibrary)\>|share/applications' "$test" || continue
    grep -qE "^// (quickshell: desktop-entry-watch\.patch$|on Arch's Quickshell: [^ ])" "$test" || basename "$test"
  done
}

@test "every QML test that reads or writes desktop entries says which Quickshell it needs" {
  run unsaid "$qml"/*-test.qml
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "the check finds a test of desktop entries that says neither, menu-apps' as it was among them" {
  setup_scratch
  local t=$SCRATCH
  grep -v '^// quickshell:' "$qml/menu-apps-test.qml" >"$t/menu-apps-test.qml"
  printf 'import "services"\nItem { AppLibrary {} }\n' >"$t/library-test.qml"
  printf '// quickshell: desktop-entry-watch.patch\n// writes ~/.local/share/applications\n' >"$t/patched-test.qml"
  printf "// on Arch's Quickshell: it asks once the folder is there\nItem { property var apps: DesktopEntries.applications }\n" >"$t/said-test.qml"
  printf "// on Arch's Quickshell:\nItem { property var apps: DesktopEntries.applications }\n" >"$t/no-reason-test.qml"
  printf 'Item { property string apps: "plain" }\n' >"$t/other-test.qml"
  run unsaid "$t"/*-test.qml
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' library-test.qml menu-apps-test.qml no-reason-test.qml)" ]
}
