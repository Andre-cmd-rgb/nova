#!/usr/bin/env bats

# tools/hyprland-check: Nova's Hyprland takes Arch's pkgrel only while
# Arch's build is the one packaging/hyprland is made from, or a rebuild of
# it whose packaging is the same but for its pkgrel. A copy of the tool runs
# in a scratch tree with a PKGBUILD's version lines, beside a stand-in
# pacman that answers -Si with the version a test gives it, and a git
# repository standing in for Arch's packaging of Hyprland, with a tag for
# each build as Arch's has. The release's step runs there too, as GitHub
# runs it, with stand-ins for what it sets up and builds.

load ../test_helper

ARCH_URL=https://gitlab.archlinux.org/archlinux/packaging/packages/hyprland.git

setup() {
  setup_scratch
  export HOME=$SCRATCH/home GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
  export GIT_AUTHOR_NAME=Arch GIT_AUTHOR_EMAIL=arch@example.org GIT_COMMITTER_NAME=Arch GIT_COMMITTER_EMAIL=arch@example.org
  mkdir -p "$HOME" "$SCRATCH/tools" "$SCRATCH/packaging/hyprland" "$SCRATCH/bin"
  cp "$REPO_ROOT/tools/hyprland-check" "$SCRATCH/tools/"
  recipe 0.57.2 1.10
  arch_packaging
  # -Si hyprland too, as the release asked before it had the check.
  cat >"$SCRATCH/bin/pacman" <<'EOF'
#!/bin/bash
# pacman's stand-in: hyprland at $PACMAN_HYPRLAND, or none when that is empty.
[[ -n ${PACMAN_HYPRLAND:-} ]] || { echo "error: package 'hyprland' was not found" >&2; exit 1; }
case "$*" in
  '-Si extra/hyprland' | '-Si hyprland') printf 'Repository      : extra\nName            : hyprland\nVersion         : %s\nDescription     : a highly customizable dynamic tiling Wayland compositor\n' "$PACMAN_HYPRLAND" ;;
  *) echo "pacman's stand-in takes no $*" >&2; exit 2 ;;
esac
EOF
  # What the step sets up and builds, saying they ran: build-package with
  # the pkgrel it found.
  cat >"$SCRATCH/tools/build-package" <<'EOF'
#!/bin/bash
echo "build-package $* $(/usr/bin/grep '^pkgrel=' "$1/PKGBUILD")" >>"$GITHUB_WORKSPACE/calls"
EOF
  printf '#!/bin/bash\necho "ci-setup $*" >>"$GITHUB_WORKSPACE/calls"\n' >"$SCRATCH/tools/ci-setup"
  printf '#!/bin/bash\necho "chown $*" >>"$GITHUB_WORKSPACE/calls"\n' >"$SCRATCH/bin/chown"
  # The tool's pause before it asks Arch's git again: said, not waited.
  printf '#!/bin/bash\necho "sleep $*" >>"$SCRATCH/sleeps"\n' >"$SCRATCH/bin/sleep"
  chmod +x "$SCRATCH/bin/pacman" "$SCRATCH/bin/chown" "$SCRATCH/bin/sleep" "$SCRATCH/tools/build-package" "$SCRATCH/tools/ci-setup"
}

teardown() { teardown_scratch; }

recipe() { # pkgver pkgrel [epoch]
  printf 'pkgname=hyprland\npkgver=%s\npkgrel=%s\n' "$1" "$2" >"$SCRATCH/packaging/hyprland/PKGBUILD"
  [[ -z ${3:-} ]] || echo "epoch=$3" >>"$SCRATCH/packaging/hyprland/PKGBUILD"
}

# Arch's packaging at <tag>: the files as they are in $SCRATCH/arch-work,
# committed and tagged, as Arch's own release tool does.
arch_build() { # tag message
  git -C "$SCRATCH/arch-work" add -A
  git -C "$SCRATCH/arch-work" commit -q -m "$2"
  git -C "$SCRATCH/arch-work" tag -a -m "$1" "$1"
}

# A PKGBUILD of Arch's at <pkgrel>, with <depends>.
arch_pkgbuild() { # pkgrel depends
  printf 'pkgname=(hyprland hyprpm)\npkgver=0.57.2\npkgrel=%s\npkgdesc="a highly customizable dynamic tiling Wayland compositor"\ndepends=(%s)\n' \
    "$1" "$2" >"$SCRATCH/arch-work/PKGBUILD"
  printf 'pkgbase = hyprland\n\tpkgver = 0.57.2\n\tpkgrel = %s\n' "$1" >"$SCRATCH/arch-work/.SRCINFO"
}

# Arch's builds of 0.57.2, as its history has them: -1; -2, a rebuild
# against a new library (pkgrel and .SRCINFO alone, and the files the build
# does not read); -3, which changes a dependency; -4, which adds a patch;
# -5, a rebuild of it by a new maintainer, who adds a .gitignore.
arch_packaging() {
  git init -q -b main "$SCRATCH/arch-work"
  arch_pkgbuild 1 'cairo gcc-libs'
  printf '[hyprland]\nsource = "github"\n' >"$SCRATCH/arch-work/.nvchecker.toml"
  arch_build 0.57.2-1 'upgpkg: 0.57.2-1'
  arch_pkgbuild 2 'cairo gcc-libs'
  printf '[hyprland]\nsource = "git"\n' >"$SCRATCH/arch-work/.nvchecker.toml"
  printf 'version = 1\n' >"$SCRATCH/arch-work/REUSE.toml"
  arch_build 0.57.2-2 'upgpkg: 0.57.2-2: Rebuild with hyprgraphics 0.7.0'
  arch_pkgbuild 3 'cairo libgcc libstdc++'
  arch_build 0.57.2-3 'upgpkg: 0.57.2-3: replace gcc-libs dependency'
  arch_pkgbuild 4 'cairo libgcc libstdc++'
  printf -- '--- a/x\n+++ b/x\n' >"$SCRATCH/arch-work/fix-crash.patch"
  arch_build 0.57.2-4 'upgpkg: 0.57.2-4: fix a crash'
  arch_pkgbuild 5 'cairo libgcc libstdc++'
  { printf '# Maintainer: Someone New <new@example.org>\n# Contributor: Caleb Maclennan <caleb@example.org>\n'; cat "$SCRATCH/arch-work/PKGBUILD"; } >"$SCRATCH/arch-work/PKGBUILD.new"
  mv "$SCRATCH/arch-work/PKGBUILD.new" "$SCRATCH/arch-work/PKGBUILD"
  printf '*.pkg.tar.zst\nsrc/\n' >"$SCRATCH/arch-work/.gitignore"
  arch_build 0.57.2-5 'upgpkg: 0.57.2-5: rebuild; new maintainer'
  git clone -q --bare "$SCRATCH/arch-work" "$SCRATCH/arch.git"
}

check() { # version [option...]
  local version=$1
  shift
  PACMAN_HYPRLAND=$version PATH="$SCRATCH/bin:$PATH" "$SCRATCH/tools/hyprland-check" --arch-git "file://$SCRATCH/arch.git" "$@"
}

pkgrel() { sed -n 's/^pkgrel=//p' "$SCRATCH/packaging/hyprland/PKGBUILD"; }

@test "Arch's build the PKGBUILD is made from: Nova's, at the PKGBUILD's own pkgrel, without asking Arch's git" {
  rm -rf -- "$SCRATCH/arch.git"
  run check 0.57.2-1 --write
  [ "$status" -eq 0 ]
  [ "$output" = "hyprland-check: Arch's Hyprland is 0.57.2-1, the build packaging/hyprland is made from: Nova's is 0.57.2-1.10" ]
  [ "$(pkgrel)" = 1.10 ]
}

@test "a rebuild of it, only its pkgrel and what the build does not read changed, is Nova's at Arch's pkgrel" {
  run check 0.57.2-2
  [ "$status" -eq 0 ]
  [ "$output" = "hyprland-check: Arch's Hyprland is 0.57.2-2, a rebuild of 0.57.2-1, the build packaging/hyprland is made from: Nova's is 0.57.2-2.10" ]
  # Asked alone, it writes nothing; --write writes the pkgrel.
  [ "$(pkgrel)" = 1.10 ]
  run check 0.57.2-2 --write
  [ "$status" -eq 0 ]
  [ "$(pkgrel)" = 2.10 ]
}

@test "a later pkgrel of Arch's that changed its recipe is not Nova's, and says the PKGBUILD is to move onto it (3)" {
  # Arch's 0.54.2-2 replaced gcc-libs among the dependencies; a build of
  # 0.54.2-1's recipe as 2.x would have replaced Arch's with the old ones.
  run check 0.57.2-3 --write
  [ "$status" -eq 3 ]
  [ "$output" = "hyprland-check: Arch's Hyprland is 0.57.2-3, whose packaging is not the one of 0.57.2-1, the build packaging/hyprland is made from (PKGBUILD): not Nova's, until packaging/hyprland is moved onto it (docs/packaging.md, hyprland)" ]
  [ "$(pkgrel)" = 1.10 ]
  run check 0.57.2-4
  [ "$status" -eq 3 ]
  [[ $output == *"0.57.2-1, the build packaging/hyprland is made from (PKGBUILD, fix-crash.patch): not Nova's"* ]]
}

@test "a rebuild that changed only who maintains it, in the PKGBUILD's comments, and its .gitignore is a rebuild" {
  recipe 0.57.2 4.11
  run check 0.57.2-5 --write
  [ "$status" -eq 0 ]
  [ "$output" = "hyprland-check: Arch's Hyprland is 0.57.2-5, a rebuild of 0.57.2-4, the build packaging/hyprland is made from: Nova's is 0.57.2-5.11" ]
  [ "$(pkgrel)" = 5.11 ]
  # Any other comment of the PKGBUILD's still counts.
  recipe 0.57.2 4.11
  { cat "$SCRATCH/arch-work/PKGBUILD"; printf '# build with the patch above\n'; } >"$SCRATCH/arch-work/PKGBUILD.new"
  mv "$SCRATCH/arch-work/PKGBUILD.new" "$SCRATCH/arch-work/PKGBUILD"
  sed -i 's/^pkgrel=5$/pkgrel=6/' "$SCRATCH/arch-work/PKGBUILD"
  arch_build 0.57.2-6 'upgpkg: 0.57.2-6'
  git -C "$SCRATCH/arch.git" fetch -q "$SCRATCH/arch-work" 'refs/tags/*:refs/tags/*'
  run check 0.57.2-6
  [ "$status" -eq 3 ]
  [[ $output == *"not the one of 0.57.2-4, the build packaging/hyprland is made from (PKGBUILD)"* ]]
}

@test "the PKGBUILD moved onto a later build of Arch's takes an earlier one of the same recipe, at its pkgrel" {
  recipe 0.57.2 2.11
  run check 0.57.2-1 --write
  [ "$status" -eq 0 ]
  [ "$output" = "hyprland-check: Arch's Hyprland is 0.57.2-1, a rebuild of 0.57.2-2, the build packaging/hyprland is made from: Nova's is 0.57.2-1.11" ]
  [ "$(pkgrel)" = 1.11 ]
  # An earlier build of another recipe (a snapshot older than the PKGBUILD's
  # build) is not one to move onto: a release ships it as Arch's (1).
  recipe 0.57.2 4.11
  run check 0.57.2-3
  [ "$status" -eq 1 ]
  [[ $output == *"not the one of 0.57.2-4, the build packaging/hyprland is made from (fix-crash.patch)"* ]]
}

@test "another version, an epoch, or a pkgrel of Arch's with a dot, is not Nova's" {
  local version
  for version in 0.58.0-1 0.57.1-3 1:0.57.2-1; do
    run check "$version" --write
    [ "$status" -eq 1 ]
    [ "$output" = "hyprland-check: Arch's Hyprland is $version, and packaging/hyprland is for 0.57.2: not Nova's, until packaging/hyprland is moved onto it (docs/packaging.md, hyprland)" ]
    [ "$(pkgrel)" = 1.10 ]
  done
  # makepkg takes a pkgrel of one dot: 2.1 cannot be followed by Nova's 10.
  run check 0.57.2-2.1
  [ "$status" -eq 1 ]
  [[ $output == "hyprland-check: Arch's Hyprland is 0.57.2-2.1, whose pkgrel has a dot, "* ]]
}

@test "no answer: a PKGBUILD without Nova's revision or with an epoch, no hyprland, or Arch's git without the builds" {
  local rel
  for rel in 1 1.1.10 a.10; do
    recipe 0.57.2 "$rel"
    run check 0.57.2-1
    [ "$status" -eq 2 ]
    [ "$output" = "hyprland-check: pkgrel=$rel in packaging/hyprland/PKGBUILD is not Arch's pkgrel, a dot, and Nova's revision (1.10)" ]
  done
  recipe 0.57.2 1.10 1
  run check 0.57.2-1
  [ "$status" -eq 2 ]
  recipe 0.57.2 1.10
  run check ''
  [ "$status" -eq 2 ]
  [ "$output" = "hyprland-check: pacman knows no hyprland" ]
  # A build Arch's git has no tag of, and a git that does not answer.
  run check 0.57.2-9
  [ "$status" -eq 2 ]
  [[ $output == "hyprland-check: Arch's git of Hyprland's packaging gave no builds 0.57.2-1 and 0.57.2-9 (file://$SCRATCH/arch.git): "* ]]
  rm -rf -- "$SCRATCH/arch.git"
  run check 0.57.2-2 --write
  [ "$status" -eq 2 ]
  [ "$(pkgrel)" = 1.10 ]
}

# A git whose fetches fail, as gitlab.archlinux.org's do now and then: the
# first <n> of them, and then the real git's.
failing_git() { # n
  cat >"$SCRATCH/bin/git" <<EOF
#!/bin/bash
if [[ \$* == *' fetch '* ]]; then
  echo fetch >>'$SCRATCH/fetches'
  if (( \$(/usr/bin/wc -l <'$SCRATCH/fetches') <= $1 )); then
    echo 'fatal: unable to access: The requested URL returned error: 502' >&2
    exit 128
  fi
fi
exec /usr/bin/git "\$@"
EOF
  chmod +x "$SCRATCH/bin/git"
}

@test "Arch's git failing a fetch is asked once more, after a short pause, and twice is no answer" {
  failing_git 1
  run check 0.57.2-2
  [ "$status" -eq 0 ]
  [[ $output == "hyprland-check: Arch's Hyprland is 0.57.2-2, a rebuild of 0.57.2-1, "* ]]
  [ "$(cat "$SCRATCH/sleeps")" = "sleep 10" ]
  rm -f "$SCRATCH/fetches" "$SCRATCH/sleeps"
  failing_git 2
  run check 0.57.2-2 --write
  [ "$status" -eq 2 ]
  [[ $output == "hyprland-check: Arch's git of Hyprland's packaging gave no builds 0.57.2-1 and 0.57.2-2 "*"error: 502"* ]]
  [ "$(cat "$SCRATCH/sleeps")" = "sleep 10" ]
  [ "$(wc -l <"$SCRATCH/fetches")" -eq 2 ]
  [ "$(pkgrel)" = 1.10 ]
}

@test "the repository's PKGBUILD has a pkgrel the check reads, and Arch's build it names passes without git" {
  local pkgver pkgrel
  pkgver=$(sed -n 's/^pkgver=//p' "$REPO_ROOT/packaging/hyprland/PKGBUILD")
  pkgrel=$(sed -n 's/^pkgrel=//p' "$REPO_ROOT/packaging/hyprland/PKGBUILD")
  run env PATH="$SCRATCH/bin:$PATH" PACMAN_HYPRLAND="$pkgver-${pkgrel%.*}" "$REPO_ROOT/tools/hyprland-check" --arch-git "file://$SCRATCH/none"
  [ "$status" -eq 0 ]
  [ "$output" = "hyprland-check: Arch's Hyprland is $pkgver-${pkgrel%.*}, the build packaging/hyprland is made from: Nova's is $pkgver-$pkgrel" ]
}

# Runs $SCRATCH/step.sh in the scratch tree as GitHub runs a step whose
# shell is bash, with Arch's Hyprland at <version>, and Arch's git the
# scratch one: a stand-in git takes it for gitlab.archlinux.org's, which
# the tool asks by default, and calls the real git; the step's own git
# config --system, which on this computer would be /etc's, it only says.
run_step() { # version
  cat >"$SCRATCH/bin/git" <<EOF
#!/bin/bash
if [[ \$1 == config && \$2 == --system ]]; then
  echo "git \$*" >>"\$GITHUB_WORKSPACE/calls"
  exit 0
fi
url='$ARCH_URL' ours='file://$SCRATCH/arch.git'
args=()
for arg in "\$@"; do args+=("\${arg/#"\$url"/"\$ours"}"); done
exec /usr/bin/git "\${args[@]}"
EOF
  chmod +x "$SCRATCH/bin/git"
  (cd "$SCRATCH" && PACMAN_HYPRLAND=$1 GITHUB_WORKSPACE="$SCRATCH" GIT_CONFIG_SYSTEM="$SCRATCH/gitconfig" PATH="$SCRATCH/bin:$PATH" \
    bash --noprofile --norc -eo pipefail step.sh)
}

@test "the release builds Nova's Hyprland on Arch's build, or a rebuild of it, at Arch's pkgrel" {
  take_step release.yml hyprland 'Build hyprland'
  workflow_step release.yml hyprland 'Build hyprland' | grep -qF 'ARCH_DATE: ${{ needs.pin.outputs.arch_date }}'
  ARCH_DATE=2026/12/01 run run_step 0.57.2-1
  [ "$status" -eq 0 ]
  grep -q '^ci-setup --date 2026/12/01$' "$SCRATCH/calls"
  grep -qx "git config --system --add safe.directory $SCRATCH" "$SCRATCH/calls"
  grep -qx 'build-package packaging/hyprland out/pkgs pkgrel=1.10' "$SCRATCH/calls"
  recipe 0.57.2 1.10
  rm -f "$SCRATCH/calls"
  run run_step 0.57.2-2
  [ "$status" -eq 0 ]
  [[ $output == *"hyprland-check: Arch's Hyprland is 0.57.2-2, a rebuild of 0.57.2-1, "* ]]
  grep -qx 'build-package packaging/hyprland out/pkgs pkgrel=2.10' "$SCRATCH/calls"
}

@test "the release ships Arch's on another version, and says so" {
  take_step release.yml hyprland 'Build hyprland'
  run run_step 0.58.0-1
  [ "$status" -eq 0 ]
  [[ $output == "::warning::hyprland-check: Arch's Hyprland is 0.58.0-1, "*"; this release has Arch's, without Nova's patches (xwayland:scale among them)" ]]
  fails grep -q '^build-package' "$SCRATCH/calls"
  [ "$(pkgrel)" = 1.10 ]
}

# Moving the PKGBUILD onto Arch's later build is a change to it alone, and
# Arch's in its place would drop every patch of Nova's.
@test "the release fails on a later build of Arch's whose recipe changed, rather than ship it without Nova's patches" {
  take_step release.yml hyprland 'Build hyprland'
  run run_step 0.57.2-3
  [ "$status" -eq 1 ]
  [[ $output == "::error::hyprland-check: Arch's Hyprland is 0.57.2-3, whose packaging is not the one of 0.57.2-1, "*"; a release does not ship Arch's for a recipe changed, without Nova's patches: move packaging/hyprland onto it (docs/releasing.md)" ]]
  fails grep -q '^build-package' "$SCRATCH/calls"
  [ "$(pkgrel)" = 1.10 ]
}

@test "a candidate stops before its tag on a later build of Arch's whose recipe changed, and only warns of another version" {
  take_step candidate.yml hyprland "Arch's Hyprland is one Nova's may take the place of"
  workflow_step candidate.yml hyprland "Arch's Hyprland is one Nova's may take the place of" | grep -qF 'ARCH_DATE: ${{ needs.date.outputs.arch_date }}'
  # The tag waits for it.
  grep -qE '^    needs: \[.*\bhyprland\b.*\]$' <(sed -n '/^  tag:$/,/^  [a-z0-9-]*:$/p' "$REPO_ROOT/.github/workflows/candidate.yml")
  ARCH_DATE=2026/12/01 run run_step 0.57.2-3
  [ "$status" -eq 1 ]
  [[ $output == "::error title=Nova's Hyprland::hyprland-check: Arch's Hyprland is 0.57.2-3, "*"; the release would fail on it: move packaging/hyprland onto Arch's build (docs/releasing.md)" ]]
  grep -qx 'ci-setup --date 2026/12/01' "$SCRATCH/calls"
  grep -qx "git config --system --add safe.directory $SCRATCH" "$SCRATCH/calls"
  [ "$(pkgrel)" = 1.10 ]
  ARCH_DATE=2026/12/01 run run_step 0.58.0-1
  [ "$status" -eq 0 ]
  [[ $output == "::warning title=Nova's Hyprland::hyprland-check: Arch's Hyprland is 0.58.0-1, "*"; the release will have Arch's, without Nova's patches" ]]
  ARCH_DATE=2026/12/01 run run_step 0.57.2-2
  [ "$status" -eq 0 ]
  [[ $output == "hyprland-check: Arch's Hyprland is 0.57.2-2, a rebuild of 0.57.2-1, "* ]]
  [ "$(pkgrel)" = 1.10 ]
  rm -rf -- "$SCRATCH/arch.git"
  ARCH_DATE=2026/12/01 run run_step 0.57.2-2
  [ "$status" -eq 2 ]
}

@test "without an answer the release fails, rather than release Arch's" {
  take_step release.yml hyprland 'Build hyprland'
  rm -rf -- "$SCRATCH/arch.git"
  run run_step 0.57.2-2
  [ "$status" -eq 1 ]
  [[ $output == *"hyprland-check: Arch's git of Hyprland's packaging gave no builds"* ]]
  fails grep -q '^build-package' "$SCRATCH/calls"
}

@test "a release's build of Hyprland is cached by the check too: a change to it builds again" {
  local job
  job=$(sed -n '/^  hyprland:$/,/^  [a-z0-9-]*:$/p' "$REPO_ROOT/.github/workflows/release.yml")
  grep -qF "key: hyprland-\${{ needs.pin.outputs.snapshot }}-\${{ hashFiles('packaging/hyprland/**', 'tools/hyprland-check'," <<<"$job"
}
