#!/usr/bin/env bats

# tools/flathub-key-check: CI warns from half a year before Flathub's key, in
# the file the App Center adds Flathub from, expires, and fails once it has.
# The real file is checked on days of the test's choosing (--now); keys of
# the test's own, made in a keyring of its own, show how it reads a key.

load ../test_helper

check=$REPO_ROOT/tools/flathub-key-check

setup() {
  setup_scratch
  export GNUPGHOME="$SCRATCH/gnupg"
  mkdir -m 700 "$GNUPGHOME"
  unset GITHUB_ACTIONS
}

teardown() {
  gpgconf --kill all 2>/dev/null || true
  teardown_scratch
}

@test "Flathub's key, which ends on 2027-06-14, lasts until 2026-12-13, warns from the 14th, and fails once it has ended" {
  run "$check" --now 2026-12-13
  [ "$status" -eq 0 ]
  [ "$output" = "flathub-key-check: Flathub's key lasts until 2027-06-14, 183 days from now" ]
  GITHUB_ACTIONS=true run "$check" --now 2026-12-14
  [ "$status" -eq 0 ]
  [[ $output == *"::warning title=Flathub's key::Flathub's signing key in src/apps/data/flathub.flatpakrepo expires on 2027-06-14, in 182 days"* ]]
  [[ $output == *"https://dl.flathub.org/repo/flathub.flatpakrepo"* ]]
  run "$check" --now "2027-06-14 13:00 UTC"
  [ "$status" -eq 0 ]
  [[ $output == *"expires on 2027-06-14, in 0 days"* ]]
  GITHUB_ACTIONS=true run "$check" --now 2027-06-15
  [ "$status" -eq 1 ]
  [[ $output == *"::error title=Flathub's key::Flathub's signing key in src/apps/data/flathub.flatpakrepo expired on 2027-06-14"* ]]
  # --days moves the warning, not the end.
  run "$check" --now 2026-12-14 --days 30
  [ "$status" -eq 0 ]
  [[ $output == *"lasts until 2027-06-14"* ]]
  run "$check" --now 2027-06-15 --days 0
  [ "$status" -eq 1 ]
}

# A new file from Flathub moves the key's dates, which the test above pins:
# docs/releasing.md says so, and gives the key's last day as the check reads
# it from the file.
@test "docs/releasing.md gives the key's last day as the check reads it, and says to move the dates this test pins" {
  local day section
  day=$("$check" --now 2000-01-01 | sed -n 's/^flathub-key-check: Flathub.s key lasts until \([0-9-]*\), .*/\1/p')
  [ -n "$day" ]
  section=$(awk '/^### / { on = ($0 == "### Flathub'"'"'s key") } on' "$REPO_ROOT/docs/releasing.md")
  [[ $section == *"That key expires on $day."* ]]
  [[ $section == *'Move the dates `tests/unit/tools/flathub-key-check.bats` pins'* ]]
}

@test "with --warn-only an expired key only warns, as CI's check job has it; a file it cannot read still fails" {
  GITHUB_ACTIONS=true run "$check" --now 2027-06-15 --warn-only
  [ "$status" -eq 0 ]
  [[ $output == *"::warning title=Flathub's key::Flathub's signing key in src/apps/data/flathub.flatpakrepo expired on 2027-06-14"* ]]
  [[ $output != *"::error"* ]]
  run "$check" --now 2026-12-14 --warn-only
  [ "$status" -eq 0 ]
  [[ $output == *"expires on 2027-06-14, in 182 days"* ]]
  printf '[Flatpak Repo]\nUrl=https://example.org/repo/\n' >"$SCRATCH/none.flatpakrepo"
  run "$check" --repo "$SCRATCH/none.flatpakrepo" --warn-only
  [ "$status" -eq 1 ]
}

# A .flatpakrepo of the test's own, with a new key made as gpg is told: a
# primary key that signs, or one that only certifies with a subkey that
# signs, each lasting as long as it says (100d, 3y, never). The key's
# fingerprint is left in $fpr.
keys=0
repo_with_key() { # primary-expiry [subkey-expiry]
  local usage=sign
  keys=$((keys + 1))
  (($# == 1)) || usage=cert
  gpg --batch --quiet --passphrase '' --quick-gen-key "Test $keys <test$keys@example.org>" ed25519 "$usage" "$1" 2>/dev/null
  fpr=$(gpg --batch --with-colons --list-keys "test$keys@example.org" | awk -F: '$1 == "fpr" { print $10; exit }')
  (($# == 1)) || gpg --batch --quiet --passphrase '' --quick-add-key "$fpr" ed25519 sign "$2" 2>/dev/null
  repo_of "$fpr"
}

# The .flatpakrepo again, with the key <fpr> as the keyring has it now.
repo_of() { # fpr
  printf '[Flatpak Repo]\nUrl=https://example.org/repo/\nGPGKey=%s\n' "$(gpg --batch --export "$1" | base64 -w0)" >"$SCRATCH/test.flatpakrepo"
}

# Revokes key <fpr>'s first subkey, as gpg's own menu does, and says how gpg
# reads the key then: its primary's and its subkeys' validity and uses.
revoke_subkey() { # fpr
  printf 'key 1\nrevkey\ny\n0\n\ny\nsave\n' |
    gpg --batch --pinentry-mode loopback --passphrase '' --command-fd 0 --edit-key "$1" >/dev/null 2>&1
  gpg --batch --with-colons --fixed-list-mode --show-keys <(gpg --batch --export "$1") 2>/dev/null |
    awk -F: '$1 == "pub" || $1 == "sub" { print $1 ":" $2 ":" $12 }'
}

@test "a key lasts as long as its primary key and the last of its keys that sign; one that never ends lasts" {
  repo_with_key never
  run "$check" --repo "$SCRATCH/test.flatpakrepo"
  [ "$status" -eq 0 ]
  [ "$output" = "flathub-key-check: Flathub's key never expires" ]
  repo_with_key 3y
  run "$check" --repo "$SCRATCH/test.flatpakrepo"
  [ "$status" -eq 0 ]
  [[ $output == *"lasts until "* ]]
  # A primary that lasts, whose only signing key does not; and a signing
  # subkey that would last, whose primary does not. (99 days just after
  # midnight, UTC.)
  repo_with_key 3y 100d
  run "$check" --repo "$SCRATCH/test.flatpakrepo"
  [ "$status" -eq 0 ]
  [[ $output =~ expires\ on\ [0-9-]+,\ in\ (99|100)\ days ]]
  repo_with_key 100d 3y
  run "$check" --repo "$SCRATCH/test.flatpakrepo"
  [ "$status" -eq 0 ]
  [[ $output =~ expires\ on\ [0-9-]+,\ in\ (99|100)\ days ]]
}

@test "a revoked key that signs lasts for nothing: a primary that only certifies, its one signing subkey revoked, fails" {
  # Counted as lasting, a key Flathub revoked would pass for three years.
  repo_with_key 3y 3y
  run revoke_subkey "$fpr"
  [[ ${lines[0]} =~ ^pub:[^r]:cC$ && ${lines[1]} == sub:r:s && ${#lines[@]} -eq 2 ]]
  repo_of "$fpr"
  run "$check" --repo "$SCRATCH/test.flatpakrepo"
  [ "$status" -eq 1 ]
  [[ $output != *"lasts until"* && $output != *"holds no one key"* ]]
}

@test "it says why a key cannot sign: revoked, or none of it made to sign; and that gpg is missing" {
  # Each was "expired on 1970-01-01", and a gpg missing "no one key gpg can
  # read".
  local said="has no signing key that is not revoked, so flatpak cannot check what Flathub signs with it"
  repo_with_key 3y 3y
  revoke_subkey "$fpr" >/dev/null
  repo_of "$fpr"
  run "$check" --repo "$SCRATCH/test.flatpakrepo"
  [ "$status" -eq 1 ]
  [[ $output == *"$said"* ]]
  # Its primary revoked, by the certificate gpg made with the key.
  repo_with_key never never
  sed 's/^:-----/-----/' "$GNUPGHOME/openpgp-revocs.d/$fpr.rev" | gpg --batch --quiet --import 2>/dev/null
  repo_of "$fpr"
  run "$check" --repo "$SCRATCH/test.flatpakrepo"
  [ "$status" -eq 1 ]
  [[ $output == *"$said"* ]]
  # A primary that only certifies, and a subkey that only encrypts.
  keys=$((keys + 1))
  gpg --batch --quiet --passphrase '' --quick-gen-key "Test $keys <test$keys@example.org>" ed25519 cert 3y 2>/dev/null
  fpr=$(gpg --batch --with-colons --list-keys "test$keys@example.org" | awk -F: '$1 == "fpr" { print $10; exit }')
  gpg --batch --quiet --passphrase '' --quick-add-key "$fpr" cv25519 encr 3y 2>/dev/null
  repo_of "$fpr"
  run "$check" --repo "$SCRATCH/test.flatpakrepo"
  [ "$status" -eq 1 ]
  [[ $output == *"$said"* ]]
  # No gpg: what it runs before it would ask gpg, and nothing more.
  local tool
  mkdir "$SCRATCH/no-gpg"
  for tool in dirname date sed mktemp base64 awk rm; do ln -s "$(command -v "$tool")" "$SCRATCH/no-gpg/$tool"; done
  PATH=$SCRATCH/no-gpg run "$check"
  [ "$status" -eq 1 ]
  [ "$output" = "flathub-key-check: gpg, which reads Flathub's key, is not installed" ]
}

@test "a file with no key it can read fails, and so does an unknown argument" {
  printf '[Flatpak Repo]\nUrl=https://example.org/repo/\n' >"$SCRATCH/none.flatpakrepo"
  run "$check" --repo "$SCRATCH/none.flatpakrepo"
  [ "$status" -eq 1 ]
  [[ $output == *"holds no one key gpg can read"* ]]
  printf '[Flatpak Repo]\nGPGKey=bm90IGEga2V5\n' >"$SCRATCH/junk.flatpakrepo"
  run "$check" --repo "$SCRATCH/junk.flatpakrepo"
  [ "$status" -eq 1 ]
  run "$check" --bogus
  [ "$status" -eq 2 ]
}

# Where it runs: in CI's check job, beside the check of Nova's own key, which
# candidate.yml runs too, only warning once the key has expired, as a push
# cannot fix that (review177: a hard failure there would stop every push and
# candidate, an unrelated security release among them); and in recipes.yml,
# before it fetches Flathub's catalog with the key, failing then: every day
# (daily.yml), and before each candidate and release, which that fetch would
# stop anyway.
@test "CI's check job runs it beside keyring-check, warning only; recipes.yml runs it before it fetches Flathub's catalog" {
  local job
  job=$(awk '/^  [a-z-]+:$/ { name = $1 } name == "check:"' "$REPO_ROOT/.github/workflows/ci.yml")
  grep -qxF '        run: tools/keyring-check' <<<"$job"
  grep -qxF '        run: tools/flathub-key-check --warn-only' <<<"$job"
  job=$(awk '/^  [a-z-]+:$/ { name = $1 } name == "check:"' "$REPO_ROOT/.github/workflows/recipes.yml")
  grep -nE '^        run: tools/flathub-key-check$|^      - id: check$|flatpak --user' <<<"$job" | cut -d: -f2- |
    diff - <(printf '%s\n' '        run: tools/flathub-key-check' '      - id: check' \
      "          flathub() { sudo -u builder -H env FLATPAK_USER_DIR=/tmp/flathub timeout -k 10 120 flatpak --user \"\$@\"; }")
  grep -q 'uses: ./.github/workflows/recipes.yml' "$REPO_ROOT/.github/workflows/daily.yml"
}
