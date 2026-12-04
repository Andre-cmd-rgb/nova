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
  run check new
  [ "$status" -eq 1 ]
  [ "$output" = 'kernel-version-check: packaging/linux-nova changed since v1.0.0-rc.1, but linux-nova is still 7.3.6.arch1-1: raise pkgrel' ]
  kernel 7.3.6.arch1 2
  commit 'fix(kernel): raise pkgrel'
  run check new
  [ "$status" -eq 0 ]
  [ "$output" = 'kernel-version-check: linux-nova 7.3.6.arch1-2, after 7.3.6.arch1-1 in v1.0.0-rc.2' ]
}

@test "new: a release with packaging/linux-nova as the one before had it passes, and so does the first" {
  run check new
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  git tag v1.0.0-rc.1
  write_file README 'Nova, again'
  commit 'docs: the README'
  git tag v1.0.0-rc.2
  run check new
  [ "$status" -eq 0 ]
  [ "$output" = 'kernel-version-check: packaging/linux-nova as v1.0.0-rc.1 had it, linux-nova 7.3.6.arch1-1' ]
}

@test "unbuilt: a version the release at or before the commit shipped is not built again" {
  git tag v1.0.0-rc.1
  write_file README 'Nova, again'
  commit 'docs: the README'
  # A run on main, or the release after, with the cache lost.
  run check unbuilt HEAD
  [ "$status" -eq 1 ]
  [[ $output == 'kernel-version-check: linux-nova 7.3.6.arch1-1 is not in the kernel cache, and v1.0.0-rc.1 shipped it:'* ]]
  # The release that brings a new version builds it: its own tag is not
  # the one before it.
  kernel 7.3.7.arch1 1
  commit 'feat(kernel): 7.3.7'
  git tag v1.0.0-rc.2
  run check unbuilt HEAD^
  [ "$status" -eq 0 ]
  run check unbuilt HEAD
  [ "$status" -eq 1 ]
}

@test "an epoch is part of the version" {
  git tag v1.0.0-rc.1
  printf 'epoch=1\n' >>packaging/linux-nova/PKGBUILD
  commit 'fix(kernel): an epoch'
  run check unbuilt HEAD
  [ "$status" -eq 0 ]
  [ "$output" = 'kernel-version-check: linux-nova 1:7.3.6.arch1-1, after 7.3.6.arch1-1 in v1.0.0-rc.1' ]
}

@test "it says how it is used when the words are wrong" {
  run check
  [ "$status" -eq 2 ]
  [[ $output == *'tools/kernel-version-check unbuilt <commit>'* ]]
  run check unbuilt
  [ "$status" -eq 2 ]
  run check new HEAD
  [ "$status" -eq 2 ]
}
