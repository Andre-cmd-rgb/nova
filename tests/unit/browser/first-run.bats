#!/usr/bin/env bats

# Chrome's first run (data/browser/nova-first-run.json): what Chrome would ask
# in a dialog of its own is answered by its managed policy, for Chrome and
# Chromium alike.

load ../test_helper

setup() { setup_scratch; }
teardown() { teardown_scratch; }

# Chrome skips its first-run dialog (make it the default browser, send usage
# statistics) when usage statistics are set by policy
# (chrome/browser/first_run/first_run_internal_posix.cc). Settings → Default
# Apps sets the default browser; Chrome never asks or checks. Nor does it ask
# about its ad privacy features (Privacy Sandbox). The EU's search engine
# choice is left to the user.
@test "Chrome sends no usage statistics, never asks to be the default browser or about ad privacy, and shows no promotions" {
  make -s -C "$REPO_ROOT" DESTDIR="$SCRATCH/root" install-browser
  local browser policy
  for browser in opt/chrome chromium; do
    policy=$SCRATCH/root/etc/$browser/policies/managed/nova-first-run.json
    [ "$(jq -c 'to_entries | map(select(.value == false) | .key) | sort' "$policy")" = \
      '["DefaultBrowserSettingEnabled","MetricsReportingEnabled","PrivacySandboxPromptEnabled","PromotionsEnabled"]' ]
    [ "$(jq length "$policy")" -eq 4 ]
    [ "$(stat -c %a "$policy")" = 644 ]
  done
}

# pacman keeps an edit of a policy across updates: the way to change one of
# Nova's answers.
@test "an edit of Nova's Chrome policies is kept across updates" {
  local file
  for file in etc/opt/chrome/policies/managed/nova-first-run.json etc/chromium/policies/managed/nova-first-run.json; do
    grep -qxF "  $file" "$REPO_ROOT/packaging/nova/PKGBUILD"
  done
}
