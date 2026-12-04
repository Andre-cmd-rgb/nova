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

# The package builds with a plain `cargo build --release` (PKGBUILD's
# build()), which builds only Cargo.toml's default-members: every program
# make install takes from cargo's target/release must be one of theirs, or
# the package's install fails for want of it. Read from the files alone, with
# no git: the package's check() runs the tests in its own copy.
@test "every program make install takes from cargo's output is built by a plain cargo build" {
  local defaults member built='' wanted name missing=()
  # The list, on one line or several, each line's comment taken out before
  # its end (a "]" in a comment ends nothing).
  defaults=$(awk '/^default-members *= *\[/ { on = 1; sub(/^default-members *= *\[/, "") }
    on { sub(/#.*/, ""); if (sub(/\].*/, "")) { print; exit } print }' "$REPO_ROOT/Cargo.toml" |
    tr -d '" ' | tr ',' '\n' | sed '/^$/d')
  [ -n "$defaults" ]
  # What each builds: its package's name, and its programs' and library's.
  while IFS= read -r member; do
    built+=$(sed -n 's/^name *= *"\([^"]*\)"/\1/p' "$REPO_ROOT/$member/Cargo.toml" | tr - _)$'\n'
  done <<<"$defaults"
  wanted=$(find "$REPO_ROOT" -name install.mk -not -path "$REPO_ROOT/target/*" -not -path "$REPO_ROOT/.git/*" -print0 |
    xargs -0 grep -ho 'target)/release/[A-Za-z0-9_.-]*' | sed 's|.*/release/||' | sort -u)
  [ -n "$wanted" ]
  for name in $wanted; do
    if [[ $name == lib*.so ]]; then
      name=${name#lib}
      name=${name%.so}
    fi
    grep -qxF -- "${name//-/_}" <<<"$built" || missing+=("$name")
  done
  [ "${#missing[@]}" -eq 0 ] || { printf 'not built by a plain cargo build (default-members): %s\n' "${missing[@]}"; false; }
}

# Two components once named their install rules alike (install-battery): make
# kept the later recipe, said so on its error stream, and the earlier
# component's files were never installed.
@test "no two rules share a name: make says nothing while it reads them" {
  local said
  said=$(make -n -C "$REPO_ROOT" DESTDIR="$BATS_TEST_TMPDIR/root" install 2>&1 >/dev/null)
  [ -z "$said" ] || { echo "$said"; false; }
}
