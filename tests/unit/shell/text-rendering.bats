#!/usr/bin/env bats

# The shell's text is crisp on a monitor of ordinary density (about 90 to
# 140 pixels an inch, at scale 1), not only on a HiDPI panel. Qt Quick draws
# text from distance fields unless told otherwise: shapes that scale well,
# never fitted to the pixel grid, so soft at scale 1 (12-04, a 27" 1440p
# monitor beside a 4K laptop panel). Quickshell's NativeTextRendering pragma
# has the shell draw it as the apps do, by FreeType, fitted to each display's
# own pixels with fontconfig's hinting, at whatever density each display has.
#
# Quickshell reads a pragma from the file it starts with, and only above the
# first line that begins with "import" (src/launch/launch.cpp), so one
# written lower is a comment like any other.

load ../test_helper

# The pragmas <file> gives Quickshell, a line each, read as Quickshell reads
# them.
pragmas() {
  awk '{ line = $0; gsub(/^[ \t]+|[ \t]+$/, "", line) }
    line ~ /^import/ { exit }
    line ~ /^\/\/@ pragma / { sub(/^\/\/@ pragma +/, "", line); print line }' "$1"
}

@test "every file Quickshell starts the shell or the login screen from draws its text natively" {
  local file count=0
  # shell.qml (nova-launch-shell) and greeter.qml (nova-greeter-session):
  # the shell's folder holds its entry points alone.
  for file in "$REPO_ROOT"/src/shell/*.qml; do
    count=$((count + 1))
    pragmas "$file" | grep -qx NativeTextRendering || {
      echo "${file#"$REPO_ROOT"/} does not draw its text natively: '//@ pragma NativeTextRendering' above its first import" >&2
      return 1
    }
  done
  ((count >= 2))
}

@test "no text in the shell goes back to distance fields or curves" {
  run grep -rnE 'renderType:.*(QtRendering|CurveRendering)' --include='*.qml' "$REPO_ROOT/src/shell"
  [ "$status" -eq 1 ]
}

@test "a pragma is read above the first import, not below it" {
  setup_scratch
  printf '// A comment.\n//@ pragma NativeTextRendering\n\nimport QtQuick\n' >"$SCRATCH/above.qml"
  printf 'import QtQuick\n//@ pragma NativeTextRendering\n' >"$SCRATCH/below.qml"
  printf '  //@ pragma   UseQApplication  \n//@ pragma NativeTextRendering\nimport QtQuick\n' >"$SCRATCH/spaced.qml"
  [ "$(pragmas "$SCRATCH/above.qml")" = NativeTextRendering ]
  [ -z "$(pragmas "$SCRATCH/below.qml")" ]
  [ "$(pragmas "$SCRATCH/spaced.qml" | tr '\n' ' ')" = "UseQApplication NativeTextRendering " ]
}
