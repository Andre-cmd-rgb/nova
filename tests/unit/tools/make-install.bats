#!/usr/bin/env bats

# `make install` lays Nova out under DESTDIR, and only there: the nova
# package's own `make DESTDIR="$pkgdir" install`, CI's scratch root, a test's.
# With no DESTDIR it would write into this system's /, which pacman owns. Run
# with -n, so a make that took the root would print, not write.

load ../test_helper

@test "make install refuses this system's own / as its root" {
  local root
  for root in '' / // /usr/..; do
    run make -n -C "$REPO_ROOT" DESTDIR="$root" install
    [ "$status" -ne 0 ]
    [[ $output == *"make install needs DESTDIR"* ]]
    run make -n -C "$REPO_ROOT" DESTDIR="$root" install-bash
    [ "$status" -ne 0 ]
    [[ $output == *"make install needs DESTDIR"* ]]
  done
  run env -u DESTDIR make -n -C "$REPO_ROOT" install
  [ "$status" -ne 0 ]
}

@test "make install takes any other root, and the targets that are not an install need none" {
  run make -n -C "$REPO_ROOT" DESTDIR="$BATS_TEST_TMPDIR/root" install-bash
  [ "$status" -eq 0 ]
  [[ $output == *"$BATS_TEST_TMPDIR/root"* ]]
  run make -s -C "$REPO_ROOT" --eval='print-%: ; @echo $($*)' print-PREFIX
  [ "$status" -eq 0 ]
  [ "$output" = /usr ]
}
