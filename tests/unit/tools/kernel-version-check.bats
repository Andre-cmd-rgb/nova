#!/usr/bin/env bats

# tools/kernel-version-check: each linux-nova build a release ships has a
# package version of its own. In a scratch repository with tags of its own,
# with the PKGBUILD's version lines and a configuration beside it.

load ../test_helper

setup() {
  setup_scratch
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
  export GIT_AUTHOR_NAME=Nova GIT_AUTHOR_EMAIL=nova@example.org
  export GIT_COMMITTER_NAME=Nova GIT_COMMITTER_EMAIL=nova@example.org
  cd "$SCRATCH"
  git init -q -b main .
  mkdir -p packaging/linux-nova
  kernel 7.3.6.arch1 1
  write_file packaging/linux-nova/config.x86_64 'CONFIG_HZ_1000=y'
  write_file README 'Nova'
  commit 'feat(kernel): 7.3.6'
}

teardown() { teardown_scratch; }

kernel() { # pkgver pkgrel
  printf 'pkgbase=linux-nova\npkgver=%s\npkgrel=%s\nexport KBUILD_BUILD_TIMESTAMP="$(date -Ru)"\n' "$1" "$2" \
    >packaging/linux-nova/PKGBUILD
}
commit() { git add -A && git commit -q -m "$1"; }
check() { "$REPO_ROOT/tools/kernel-version-check" "$@"; }

@test "new: a change to packaging/linux-nova since the release before must come with a new version" {
  git tag v1.0.0-rc.1
  write_file packaging/linux-nova/config.x86_64 'CONFIG_HZ_1000=y
CONFIG_TCP_CONG_BBR=y'
  commit 'feat(kernel): BBR'
  git tag v1.0.0-rc.2
  # The release being built, whose tag is on HEAD, is not the one before.
  run check new v1.0.0-rc.2
  [ "$status" -eq 1 ]
  [[ $output == 'kernel-version-check: packaging/linux-nova changed since v1.0.0-rc.1, but linux-nova is still 7.3.6.arch1-1: raise pkgrel'* ]]
  [[ $output == *'docs/releasing.md'* ]]
  kernel 7.3.6.arch1 2
  commit 'fix(kernel): raise pkgrel'
  git tag -f v1.0.0-rc.2
  run check new v1.0.0-rc.2
  [ "$status" -eq 0 ]
  [ "$output" = 'kernel-version-check: linux-nova 7.3.6.arch1-2, after 7.3.6.arch1-1 in v1.0.0-rc.1' ]
}

@test "new: a release with packaging/linux-nova as the one before had it passes" {
  git tag v1.0.0-rc.1
  write_file README 'Nova, again'
  commit 'docs: the README'
  git tag v1.0.0-rc.2
  run check new v1.0.0-rc.2
  [ "$status" -eq 0 ]
  [ "$output" = 'kernel-version-check: packaging/linux-nova as v1.0.0-rc.1 had it, linux-nova 7.3.6.arch1-1' ]
}

@test "with no release before, both pass, and say so" {
  run check new
  [ "$status" -eq 0 ]
  [ "$output" = 'kernel-version-check: no release before this one' ]
  # The first release's own tag is not one before it.
  git tag v1.0.0-rc.1
  run check unbuilt v1.0.0-rc.1
  [ "$status" -eq 0 ]
  [ "$output" = 'kernel-version-check: no release before this one' ]
  # Tags of another kind are no releases.
  git tag nightly
  git tag -d v1.0.0-rc.1 >/dev/null
  run check unbuilt
  [ "$status" -eq 0 ]
  [ "$output" = 'kernel-version-check: no release before this one' ]
}

@test "unbuilt: a version the release before shipped is not built again, on main, in a candidate or a promote" {
  git tag v1.0.0-rc.1
  write_file README 'Nova, again'
  commit 'docs: the README'
  # A run on main with the cache lost.
  run check unbuilt
  [ "$status" -eq 1 ]
  [[ $output == 'kernel-version-check: linux-nova 7.3.6.arch1-1 is not in the kernel cache, and v1.0.0-rc.1 shipped it:'* ]]
  # The candidate that brings a new version builds it, and so does a re-run
  # of it: its own tag is not the one before it.
  kernel 7.3.7.arch1 1
  commit 'feat(kernel): 7.3.7'
  git tag v1.0.0-rc.2
  run check unbuilt v1.0.0-rc.2
  [ "$status" -eq 0 ]
  [ "$output" = 'kernel-version-check: linux-nova 7.3.7.arch1-1, after 7.3.6.arch1-1 in v1.0.0-rc.1' ]
  run check unbuilt v1.0.0-rc.2
  [ "$status" -eq 0 ]
  # Its promote, the same commit under the final tag, finds the candidate,
  # which shipped it.
  git tag v1.0.0
  run check unbuilt v1.0.0
  [ "$status" -eq 1 ]
  [[ $output == *'and v1.0.0-rc.2 shipped it:'* ]]
  # And a run on main after it.
  run check unbuilt
  [ "$status" -eq 1 ]
}

@test "an epoch is part of the version" {
  git tag v1.0.0-rc.1
  printf 'epoch=1\n' >>packaging/linux-nova/PKGBUILD
  commit 'fix(kernel): an epoch'
  run check unbuilt
  [ "$status" -eq 0 ]
  [ "$output" = 'kernel-version-check: linux-nova 1:7.3.6.arch1-1, after 7.3.6.arch1-1 in v1.0.0-rc.1' ]
}

# A git that refuses the checkout (a container's root on the runner's files,
# with no safe.directory) is a failure, never "no release before".
@test "a git error fails, loudly" {
  git tag v1.0.0-rc.1
  GIT_TEST_ASSUME_DIFFERENT_OWNER=1 run check unbuilt
  [ "$status" -ne 0 ]
  [[ $output == *'dubious ownership'* ]]
  [[ $output != *'no release before'* ]]
  GIT_TEST_ASSUME_DIFFERENT_OWNER=1 run check new
  [ "$status" -ne 0 ]
  [[ $output == *'dubious ownership'* ]]
}

@test "it says how it is used when the words are wrong" {
  run check
  [ "$status" -eq 2 ]
  [[ $output == *'tools/kernel-version-check unbuilt [<tag>]'* ]]
  run check built
  [ "$status" -eq 2 ]
  run check new v1 v2
  [ "$status" -eq 2 ]
}
