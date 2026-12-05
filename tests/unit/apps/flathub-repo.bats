#!/usr/bin/env bats

# src/apps/data/flathub.flatpakrepo, which the App Center adds Flathub from
# (nova-apps-job, nova-apps-refresh) and CI fetches Flathub's catalog with:
# Flathub's address and Flathub's own signing key, read here offline. CI's
# recipes step goes on without Flathub when its catalog cannot be fetched, so
# a broken file would only turn that step yellow; this fails on one.

load ../test_helper

repo=$REPO_ROOT/src/apps/data/flathub.flatpakrepo

setup() { setup_scratch; }
teardown() { teardown_scratch; }

# The lines of a .flatpakrepo that flatpak would read otherwise than these
# tests do, a line each with its number. flatpak reads the file as a GLib
# key file: a comment (#) and a blank line are nothing to it, but a line
# that is no group and no key=value is a file it cannot load at all, "Url =
# …" and " Url=…" are Url to it as well, and of a key given twice it keeps
# the last. So past comments and blank lines, the first line is the group's
# header and every other a Key=value, or a translation of one
# (Comment[de]=…, which is no Comment to it), with nothing before the key or
# between it and its =, and no key twice.
odd_lines() { # file
  awk '/^[[:space:]]*(#|$)/ { next }
    !header++ { if ($0 != "[Flatpak Repo]") print NR ": " $0; next }
    !/^[A-Za-z][A-Za-z0-9-]*(\[[A-Za-z0-9_.@-]+\])?=/ { print NR ": " $0; next }
    seen[substr($0, 1, index($0, "=") - 1)]++ { print NR ": " $0 " (twice)" }' "$1"
}

@test "the file is read as flatpak reads it: its header, then a Key=value a line, no key twice" {
  run odd_lines "$repo"
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
  # A stray line, which flatpak could not load, and a second address, with
  # spaces or without, which it would use: each is found.
  sed '3a stray' "$repo" >"$SCRATCH/stray"
  run odd_lines "$SCRATCH/stray"
  [ "$output" = "4: stray" ]
  cp "$repo" "$SCRATCH/spaced"
  echo 'Url = http://127.0.0.1:1/repo/' >>"$SCRATCH/spaced"
  run odd_lines "$SCRATCH/spaced"
  [ "$output" = "$(($(wc -l <"$repo") + 1)): Url = http://127.0.0.1:1/repo/" ]
  sed '1a Url=http://127.0.0.1:1/repo/' "$repo" >"$SCRATCH/twice"
  run odd_lines "$SCRATCH/twice"
  [ "$output" = "4: Url=https://dl.flathub.org/repo/ (twice)" ]
  # Comments, blank lines and a translation are a file flatpak loads, as
  # it is (each was found); an address with a space before it is not, and
  # a translation given twice keeps its last.
  { echo '# Flathub, as published'; echo; sed '2a \  # a comment, indented\n\nComment[de]=Zentrales Repositorium' "$repo"; } >"$SCRATCH/said"
  run odd_lines "$SCRATCH/said"
  [ "$output" = "" ]
  { cat "$SCRATCH/said"; echo ' Url=http://127.0.0.1:1/repo/'; echo 'Comment[de]=Anders'; } >"$SCRATCH/said-more"
  run odd_lines "$SCRATCH/said-more"
  local n
  n=$(wc -l <"$SCRATCH/said")
  [ "$output" = "$((n + 1)):  Url=http://127.0.0.1:1/repo/
$((n + 2)): Comment[de]=Anders (twice)" ]
}

@test "Flathub is added from its own address, with the key Flathub publishes" {
  [ "$(sed -n 1p "$repo")" = "[Flatpak Repo]" ]
  [ "$(sed -n 's/^Url=//p' "$repo")" = "https://dl.flathub.org/repo/" ]
  # The key, as gpg reads it, in a keyring of the test's own; nothing is
  # imported. Flathub Repo Signing Key's fingerprint, as flathub.org gives it.
  export GNUPGHOME="$SCRATCH/gnupg"
  mkdir -m 700 "$GNUPGHOME"
  sed -n 's/^GPGKey=//p' "$repo" | base64 -d >"$SCRATCH/key.gpg"
  run gpg --batch --with-colons --show-keys "$SCRATCH/key.gpg"
  [ "$status" -eq 0 ]
  [ "$(awk -F: '$1 == "pub" { n++ } END { print n }' <<<"$output")" = 1 ]
  [ "$(awk -F: '$1 == "fpr" { print $10; exit }' <<<"$output")" = 6E5C05D979C76DAF93C081354184DD4D907A7CAE ]
  [[ $output == *"Flathub Repo Signing Key <flathub@flathub.org>"* ]]
}
