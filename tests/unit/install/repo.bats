#!/usr/bin/env bats

# tools/repo-build: what pacman finds at the address install.sh adds.

load ../test_helper

setup() {
  setup_scratch
  test_key
  key=$(gpg --batch --with-colons --list-keys | awk -F: '$1 == "fpr" { print $10; exit }')
  mkdir "$SCRATCH/built"
  package nova 2.0.0-1
  package nova-wallpapers 20270101.1-1
}

teardown() { teardown_scratch; }

package() { # name version [what is in it]
  local dir=$SCRATCH/package
  rm -rf "$dir" && mkdir -p "$dir/usr/share/$1"
  echo "${3:-$1}" >"$dir/usr/share/$1/file"
  printf 'pkgname = %s\npkgbase = %s\npkgver = %s\npkgdesc = a test\narch = any\nsize = 1\nbuilddate = 1\n' "$1" "$1" "$2" >"$dir/.PKGINFO"
  bsdtar -C "$dir" --zstd -cf "$SCRATCH/built/$1-$2-any.pkg.tar.zst" .PKGINFO usr
}

build() { "$REPO_ROOT/tools/repo-build" --key "$key" "$@"; }

@test "packages, databases and the key, all but the key signed, and no link" {
  build "$SCRATCH/built" "$SCRATCH/repo"
  cd "$SCRATCH/repo"
  for file in nova.db nova.files nova-2.0.0-1-any.pkg.tar.zst nova-wallpapers-20270101.1-1-any.pkg.tar.zst; do
    gpg --batch --quiet --verify "$file.sig" "$file"
  done
  [ -z "$(find . -type l)" ]
  [ "$(ls | wc -l)" -eq 9 ]
  [ "$(bsdtar -tf nova.db | grep -c /desc)" -eq 2 ]
  gpg --batch --show-keys --with-colons nova.gpg | grep -q "$key"
}

@test "a package that is published stays the one that is published" {
  build "$SCRATCH/built" "$SCRATCH/published"
  package nova-wallpapers 20270101.1-1 'built again'
  package nova 2.0.1-1
  rm "$SCRATCH/built/nova-2.0.0-1-any.pkg.tar.zst"
  build --published "file://$SCRATCH/published" "$SCRATCH/built" "$SCRATCH/repo"
  cmp "$SCRATCH/published/nova-wallpapers-20270101.1-1-any.pkg.tar.zst" "$SCRATCH/repo/nova-wallpapers-20270101.1-1-any.pkg.tar.zst"
  [ -f "$SCRATCH/repo/nova-2.0.1-1-any.pkg.tar.zst" ]
  sum=$(sha256sum <"$SCRATCH/repo/nova-wallpapers-20270101.1-1-any.pkg.tar.zst" | cut -d' ' -f1)
  bsdtar -xOf "$SCRATCH/repo/nova.db" 'nova-wallpapers-*/desc' | grep -qx "$sum"
}

# Taken for a package that is not there yet, it would be built again and go up
# over the one everybody has.
@test "where what is published cannot be read, nothing is made" {
  mkdir "$SCRATCH/bin"
  printf '#!/bin/bash\n[[ "$*" != *http_code* ]] || printf 503\nexit 22\n' >"$SCRATCH/bin/curl"
  chmod +x "$SCRATCH/bin/curl"
  PATH="$SCRATCH/bin:$PATH" run build --published https://packages.example.org "$SCRATCH/built" "$SCRATCH/repo"
  [ "$status" -eq 1 ]
  [[ $output == *"cannot be read"* ]]
  [ ! -e "$SCRATCH/repo/nova.db" ]
}

@test "a name an address cannot have stops it" {
  package nova 2.0.0+3-1
  run build "$SCRATCH/built" "$SCRATCH/repo"
  [ "$status" -eq 1 ]
  [[ $output == *"2.0.0+3"* ]]
}
