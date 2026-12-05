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
