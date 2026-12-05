#!/usr/bin/env bats

# packaging/hyprland/PKGBUILD's check() runs Hyprland's cases for its
# workspace policy (tests/state/WorkspaceLifecyclePolicy.cpp, where
# workspace-return-by-description.patch adds its own), the policy and its
# test built alone with gtest, so that one failing fails the package's
# build. Here check() runs as makepkg runs it (errexit, from srcdir), on a
# Hyprland tree of the test's own: a build/Hyprland that has the strings
# check() looks for and answers --version, and a policy and a case of its
# own, which passes or fails as the test says.

load ../test_helper

PKGBUILD=$REPO_ROOT/packaging/hyprland/PKGBUILD

setup() {
  [[ -f /usr/include/gtest/gtest.h ]] || needs gtest
  [[ -f /usr/include/hyprutils/cli/Logger.hpp ]] || needs hyprutils
  setup_scratch
  local archive strings
  archive=$(bash -c 'source "$1" >/dev/null 2>&1; echo "$_archive"' _ "$PKGBUILD")
  [[ -n $archive ]]
  TREE=$SCRATCH/$archive
  mkdir -p "$TREE/build" "$TREE/src/debug/log" "$TREE/src/state/workspace" "$TREE/tests/state"
  # A Hyprland of the strings check() greps it for, in single or double quotes.
  strings=$(sed -nE "s/^  grep -qa (['\"])(.*)\\1 \"\\\$_archive\\/build\\/Hyprland\"\$/\\2/p" "$PKGBUILD")
  [[ -n $strings ]]
  { printf '#!/bin/sh\nexit 0\n'; sed 's/^/# /' <<<"$strings"; } >"$TREE/build/Hyprland"
  chmod +x "$TREE/build/Hyprland"
  # The logger's class, whose constructor the PKGBUILD writes, and a policy.
  printf 'namespace Log {\n    class CLogger {\n      public:\n        CLogger();\n    };\n}\n' >"$TREE/src/debug/log/Logger.hpp"
  printf 'int policyAnswer() {\n    return 42;\n}\n' >"$TREE/src/state/workspace/LifecyclePolicy.cpp"
}

teardown() { teardown_scratch; }

# The policy's one case, which expects <answer>.
policy_case() { # answer
  printf '#include <gtest/gtest.h>\n\nint policyAnswer();\n\nTEST(WorkspaceLifecyclePolicy, answers) {\n    EXPECT_EQ(policyAnswer(), %s);\n}\n' "$1" \
    >"$TREE/tests/state/WorkspaceLifecyclePolicy.cpp"
}

# check() as makepkg runs it: from srcdir, errexit and an ERR trap, with
# makepkg's flags in the environment.
makepkg_check() {
  (cd "$SCRATCH" && env CXXFLAGS=-O1 LDFLAGS= bash -c \
    'set -eE; trap "echo check failed >&2" ERR; srcdir=$PWD; source "$1"; check' _ "$PKGBUILD")
}

@test "check() builds the workspace policy's cases with gtest, and runs them" {
  policy_case 42
  run makepkg_check
  [ "$status" -eq 0 ]
  [[ $output == *"[ RUN      ] WorkspaceLifecyclePolicy.answers"* ]]
  [[ $output == *"[  PASSED  ] 1 test."* ]]
}

@test "a case of the policy's that fails fails check(), and so the build" {
  policy_case 41
  run makepkg_check
  [ "$status" -ne 0 ]
  [[ $output == *"[  FAILED  ] WorkspaceLifecyclePolicy.answers"* ]]
  [[ $output == *"check failed"* ]]
}

@test "the PKGBUILD asks for gtest to check with" {
  run bash -c 'source "$1" >/dev/null 2>&1; printf "%s\n" "${checkdepends[@]}"' _ "$PKGBUILD"
  [ "$status" -eq 0 ]
  grep -qx gtest <<<"$output"
}
