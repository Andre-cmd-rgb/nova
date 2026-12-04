#!/usr/bin/env bats

# nvidia-open-nova is built in the release beside the kernel it is for
# (.github/workflows/release.yml, its nvidia job): the job puts in that
# kernel's linux-nova-headers, from the kernel job's packages, and
# tools/build-package runs makepkg --syncdeps, which installs what the
# PKGBUILD's top-level depends and makedepends name before it builds, from
# the Arch snapshot. A package only Nova's packaging builds is in no
# repository the job has: only what the job puts in first is there.

load ../test_helper

PKGBUILD=$REPO_ROOT/packaging/nvidia-open-nova/PKGBUILD

setup() { setup_scratch; }

teardown() { teardown_scratch; }

# The packages each folder under packaging/ builds.
nova_built() {
  local pkgbuild
  for pkgbuild in "$REPO_ROOT"/packaging/*/PKGBUILD; do
    (cd "$(dirname "$pkgbuild")" && env -i PATH="$PATH" CARCH=x86_64 bash -c 'source ./PKGBUILD >/dev/null 2>&1; printf "%s\n" "${pkgname[@]}"')
  done
}

# The PKGBUILD's top-level depends and makedepends, as makepkg reads them
# before it builds, or a variable it sets.
recipe() { # expression
  (cd "$(dirname "$PKGBUILD")" && env -i PATH="$PATH" CARCH=x86_64 bash -c "source ./PKGBUILD >/dev/null 2>&1; $1")
}

# The packages the release's nvidia job puts in with pacman -U before it
# builds nvidia-open-nova: out/<folder>/<name>-*.pkg.tar.zst.
installed_first() {
  awk '/^  nvidia:$/ { on = 1; next } on && /^  [a-z][a-z0-9-]*:$/ { exit }
    on && /tools\/build-package packaging\/nvidia-open-nova/ { exit } on && /pacman -U/' \
    "$REPO_ROOT/.github/workflows/release.yml" |
    grep -oE 'out/[a-z]+/[a-z0-9-]+-\*\.pkg\.tar\.zst' | sed -E 's|^out/[a-z]+/||; s|-\*\.pkg\.tar\.zst$||'
}

@test "what makepkg installs before nvidia-open-nova's build is Arch's, or put in first by the release's nvidia job" {
  local ours first dep name missing=()
  grep -q 'tools/build-package packaging/nvidia-open-nova' "$REPO_ROOT/.github/workflows/release.yml"
  first=$(installed_first)
  [ "$first" = linux-nova-headers ]
  ours=$(nova_built)
  grep -qx linux-nova <<<"$ours"
  while read -r dep; do
    name=${dep%%[<>=]*}
    grep -qxF -- "$name" <<<"$ours" || continue
    grep -qxF -- "$name" <<<"$first" || missing+=("$dep")
  done < <(recipe 'printf "%s\n" "${depends[@]}" "${makedepends[@]}"')
  [ "${#missing[@]}" -eq 0 ] || {
    printf "%s: only Nova builds it, and the release's nvidia job does not put it in first\n" "${missing[@]}"
    false
  }
}

# The package itself depends on exactly the kernel its modules are for: the
# package version its pkgver names, which package() sets.
@test "nvidia-open-nova depends on the linux-nova package version its pkgver names" {
  sed 's/^pkgver=.*/pkgver=620.73.04_7.4.arch2_3/' "$PKGBUILD" >"$SCRATCH/PKGBUILD"
  PKGBUILD=$SCRATCH/PKGBUILD
  [ "$(recipe 'echo "$_kernel"')" = 7.4.arch2-3 ]
  sed -n '/^package() {$/,/^}$/p' "$PKGBUILD" | grep -qF 'depends=("linux-nova=$_kernel" '
}
