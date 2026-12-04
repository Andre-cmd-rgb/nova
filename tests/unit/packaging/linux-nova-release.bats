#!/usr/bin/env bats

# linux-nova's release, the name the kernel gives itself (uname -r, its
# /usr/lib/modules folder): a version's first build is 7.3.6-arch-nova, a
# rebuild of it 7.3.6-arch-3-nova, Arch's next revision 7.3.6-arch2-nova
# (docs/packaging.md, "The kernel's name"). Its PKGBUILD's prepare() runs
# here on a stand-in kernel tree; no two builds may share a name, as the
# running kernel keeps its modules through an update (kernel-modules-hook,
# run here around one) only in a folder of its own; and what reads a release
# is held to that.

load ../test_helper

HOOKS=$BATS_TEST_DIRNAME/fixtures/kernel-modules-hook-0.1.7

setup() {
  setup_scratch
  BUILD=$SCRATCH/build
  mkdir -p "$SCRATCH/bin"
  # The kernel's make, as far as prepare() goes: olddefconfig leaves .config
  # as it is, and kernelrelease prints what scripts/setlocalversion makes of
  # the tree: the Makefile's version and EXTRAVERSION, each localversion*
  # file in turn (but backups, *~), then CONFIG_LOCALVERSION. The git
  # description CONFIG_LOCALVERSION_AUTO adds is only for a tree that is the
  # top of a git repository, which a tree from the tarball is not.
  cat >"$SCRATCH/bin/make" <<'MAKE'
#!/bin/bash
case " $* " in
  *" olddefconfig "*) exit 0 ;;
  *" kernelrelease "*)
    field() { sed -n "s/^$1 *= *//p" Makefile; }
    release="$(field VERSION).$(field PATCHLEVEL).$(field SUBLEVEL)$(field EXTRAVERSION)"
    for file in localversion*; do
      [[ $file != *~* && -e $file ]] && release+=$(cat "$file")
    done
    release+=$(sed -n 's/^CONFIG_LOCALVERSION="\(.*\)"$/\1/p' .config)
    echo "$release"
    ;;
  *) echo "make stand-in: $*" >&2; exit 1 ;;
esac
MAKE
  chmod +x "$SCRATCH/bin/make"
  export PATH=$SCRATCH/bin:$PATH
}

teardown() { teardown_scratch; }

# The PKGBUILD at a version and build number, with what its prepare() reads:
# the kernel tree of that version from its tarball (EXTRAVERSION empty), each
# patch it applies (Arch's sets EXTRAVERSION to its revision, or to the
# third argument; the others change nothing of the name), the
# configuration, and nova-config.sh (doing nothing here).
recipe() { # pkgver pkgrel [EXTRAVERSION Arch's patch sets]
  local version=${1%.*} revision=${1##*.} name patch
  local -a parts
  rm -rf "$BUILD"
  mkdir -p "$BUILD/src"
  sed -e "s/^pkgver=.*/pkgver=$1/" -e "s/^pkgrel=.*/pkgrel=$2/" \
    "$REPO_ROOT/packaging/linux-nova/PKGBUILD" >"$BUILD/PKGBUILD"
  IFS=. read -ra parts <<<"$version"
  mkdir -p "$BUILD/a" "$BUILD/b" "$BUILD/src/linux-$version"
  printf 'VERSION = %s\nPATCHLEVEL = %s\nSUBLEVEL = %s\nEXTRAVERSION =\nNAME = Stand-in\n' \
    "${parts[0]}" "${parts[1]}" "${parts[2]:-0}" >"$BUILD/a/Makefile"
  sed "s/^EXTRAVERSION =\$/EXTRAVERSION = ${3:--$revision}/" "$BUILD/a/Makefile" >"$BUILD/b/Makefile"
  cp "$BUILD/a/Makefile" "$BUILD/src/linux-$version/Makefile"
  echo 'A stand-in kernel tree.' >"$BUILD/src/linux-$version/README"
  # The patches in the order prepare() applies them, as makepkg leaves them.
  while IFS= read -r name; do
    if [[ $name == "linux-v$version-$revision.patch" ]]; then
      (cd "$BUILD" && diff -u a/Makefile b/Makefile) >"$BUILD/src/$name" || true
    else
      printf -- '--- a/README\n+++ b/README\n@@ -1 +1,2 @@\n A stand-in kernel tree.\n+%s\n' "$name" >"$BUILD/src/$name"
    fi
  done < <(cd "$BUILD" && env -i PATH="$PATH" CARCH=x86_64 bash -c 'source ./PKGBUILD >/dev/null
    for patch in "${source[@]}"; do patch=${patch%%::*}; patch=${patch##*/}; patch=${patch%.zst}; [[ $patch == *.patch ]] && echo "$patch"; done')
  cp "$REPO_ROOT/packaging/linux-nova/config.x86_64" "$BUILD/src/config.x86_64"
  printf '#!/bin/bash\nexit 0\n' >"$BUILD/src/nova-config.sh"
}

# prepare() as makepkg runs it, in $srcdir with errexit, then the release it
# wrote to version.
prepare_release() {
  (
    cd "$BUILD/src"
    CARCH=x86_64
    # shellcheck source=/dev/null
    source ../PKGBUILD
    set -e
    prepare >/dev/null
    cat "$BUILD/src/$_srcname/version"
  )
}

# The name the PKGBUILD gives a build, which prepare() checks the tree's
# against.
kernelname() { # pkgver pkgrel
  (
    cd "$REPO_ROOT/packaging/linux-nova"
    CARCH=x86_64
    # shellcheck source=/dev/null
    source ./PKGBUILD
    _kernelname "$@"
  )
}

# The localversion files prepare() left, which the headers package carries,
# each with what it adds.
localversions() {
  local file
  for file in "$BUILD"/src/linux-*/localversion*; do
    echo "${file##*/} $(<"$file")"
  done
}

@test "prepare() names a version's first build <version>-arch-nova" {
  # 7.3.6.arch1's first build with this name is its second: its first had
  # Arch's naming, 7.3.6-arch1-1-nova.
  recipe 7.3.6.arch1 2
  run prepare_release
  [ "$status" -eq 0 ]
  [ "$output" = 7.3.6-arch-nova ]
  [ "$(localversions)" = 'localversion.20-pkgname -nova' ]
  recipe 7.3.7.arch1 1
  run prepare_release
  [ "$status" -eq 0 ]
  [ "$output" = 7.3.7-arch-nova ]
  # A first release of a series has no SUBLEVEL in its pkgver, and the kernel
  # says .0.
  recipe 7.4.arch1 1
  run prepare_release
  [ "$status" -eq 0 ]
  [ "$output" = 7.4.0-arch-nova ]
}

@test "prepare() gives a rebuild its build number, and Arch's revisions after the first theirs" {
  recipe 7.3.6.arch1 3
  run prepare_release
  [ "$status" -eq 0 ]
  [ "$output" = 7.3.6-arch-3-nova ]
  [ "$(localversions)" = $'localversion.10-rebuild -3\nlocalversion.20-pkgname -nova' ]
  recipe 7.3.7.arch1 2
  run prepare_release
  [ "$output" = 7.3.7-arch-2-nova ]
  recipe 7.3.6.arch2 1
  run prepare_release
  [ "$status" -eq 0 ]
  [ "$output" = 7.3.6-arch2-nova ]
  recipe 7.3.6.arch2 4
  run prepare_release
  [ "$output" = 7.3.6-arch2-4-nova ]
  recipe 7.4.arch12 1
  run prepare_release
  [ "$output" = 7.4.0-arch12-nova ]
}

# A name that comes out any other way than the PKGBUILD says fails the
# build, and says what it would have been.
@test "prepare() fails on a name other than the PKGBUILD's for the build" {
  # Arch's patch names another revision than pkgver's.
  recipe 7.3.6.arch1 2 -arch3
  run prepare_release
  [ "$status" -ne 0 ]
  [[ $output == *"The kernel would be named 7.3.6-arch3-nova, not 7.3.6-arch-nova"* ]]
  # The build number written into every build, as Arch does.
  recipe 7.3.6.arch1 2
  sed -i 's/^  echo "${pkgbase#linux}" > localversion.20-pkgname$/  echo "-$pkgrel" > localversion.10-pkgrel\n&/' "$BUILD/PKGBUILD"
  grep -q 'localversion.10-pkgrel' "$BUILD/PKGBUILD"
  run prepare_release
  [ "$status" -ne 0 ]
  [[ $output == *"The kernel would be named 7.3.6-arch-2-nova, not 7.3.6-arch-nova"* ]]
}

# An epoch makes a lower version newer, whose name an earlier build may have
# had, and the name has no place for one.
@test "prepare() refuses an epoch" {
  recipe 7.3.6.arch1 2
  sed -i 's/^pkgrel=.*/&\nepoch=1/' "$BUILD/PKGBUILD"
  grep -qx 'epoch=1' "$BUILD/PKGBUILD"
  run prepare_release
  [ "$status" -ne 0 ]
  [[ $output == *"The kernel's name cannot say epoch 1"* ]]
}

# Two builds of one name would share a folder, and an update from one to the
# other would replace the running kernel's modules in it (below). Every
# build named so far and to come: Arch's naming up to 7.3.6.arch1-1, then
# Nova's, for builds 1 to 12 of each revision and release, a series' first
# release among them.
@test "no two builds have one name, in Nova's naming or in Arch's before it" {
  local pkgver pkgrel name
  local -a names=()
  for pkgver in 7.2.11.arch1 7.3.5.arch1 7.3.5.arch2; do
    for pkgrel in {1..12}; do
      names+=("${pkgver%.*}-${pkgver##*.}-$pkgrel-nova")
    done
  done
  names+=(7.3.6-arch1-1-nova)
  for pkgver in 7.3.6.arch1 7.3.6.arch2 7.3.6.arch3 7.3.6.arch11 7.3.7.arch1 7.4.arch1 7.4.arch2 7.4.1.arch1 7.4.11.arch1; do
    for pkgrel in {1..12}; do
      [[ $pkgver-$pkgrel != 7.3.6.arch1-1 ]] || continue
      name=$(kernelname "$pkgver" "$pkgrel")
      [[ $name =~ ^[0-9]+\.[0-9]+\.[0-9]+-arch[0-9]*(-[0-9]+)?-nova$ ]]
      names+=("$name")
    done
  done
  [ "${#names[@]}" -eq $((3 * 12 + 1 + 9 * 12 - 1)) ]
  run bash -c 'printf "%s\n" "$@" | sort | uniq -d' - "${names[@]}"
  [ -z "$output" ]
}

# The configuration could add to the name too.
@test "the configuration adds nothing to the kernel's name" {
  grep -qx 'CONFIG_LOCALVERSION=""' "$REPO_ROOT/packaging/linux-nova/config.x86_64"
  fails grep -q 'LOCALVERSION' "$REPO_ROOT/packaging/linux-nova/nova-config.sh"
}

# Arch's form of a name, which no build has now for Arch's first revision
# (7.3.6-arch1-1-nova), read or written anywhere in the tree: a check of a
# version, a stand-in, an example. Only the last build named so is named
# outright, as it may be the one running. And what came with it: the build
# number in every build's localversion files, and a package version read
# back out of a release by cutting its -nova off (nvidia-open-nova's
# dependency on its kernel did that; it takes its pkgver's now).
@test "nothing reads or writes Arch's form of the name" {
  local found
  found=$(git -C "$REPO_ROOT" ls-files -z | grep -zv '^tests/unit/packaging/linux-nova-release\.bats$' |
    (cd "$REPO_ROOT" && xargs -0 grep -snoIE -- '[0-9.]*-arch1-[0-9]+-nova|localversion[^[:space:]]*pkgrel|%-nova\}') |
    grep -v ':7\.3\.6-arch1-1-nova$' || true)
  [ -z "$found" ] || { echo "$found"; false; }
}

# kernel-modules-hook, a dependency of the nova package, keeps the running
# kernel's modules through a kernel update: before pacman's transaction it
# copies the running kernel's folder to /usr/lib/modules/backup, and after
# it copies back whatever of it is missing, then removes the copy. Its two
# hooks, as Arch's kernel-modules-hook 0.1.7-3 installs them, are the
# fixture. Their commands run as pacman runs them, with /usr/lib/modules in
# a scratch root and the running kernel's name in KVER, which they read
# before uname -r.
modules_hook() { # pre|post running-release
  local exec
  exec=$(sed -n 's/^Exec = //p' "$HOOKS/10-linux-modules-$1.hook")
  [[ $exec == *'"/usr/lib/modules/'* ]]
  exec=${exec//\/usr\/lib\/modules/$ROOT/usr/lib/modules}
  (export KVER=$2 && eval "$exec") 2>/dev/null
}

need_rsync() {
  command -v rsync >/dev/null && return 0
  # CI asks for every test (NOVA_STRICT_TESTS): there a skip would pass what
  # was never run.
  [[ -z ${NOVA_STRICT_TESTS:-} ]] || { echo "rsync is missing" >&2; return 1; }
  skip "no rsync"
}

# A build's package, as far as its folder in /usr/lib/modules goes: the
# image, its pkgbase, two modules and one only this build has, each saying
# which build it is of. Named by prepare(), or by the third argument.
build_package() { # pkgver pkgrel [name]
  local build=$1-$2 name=${3:-} folder
  [[ -n $name ]] || { recipe "$1" "$2" && name=$(prepare_release); }
  folder=$SCRATCH/pkg/$build/usr/lib/modules/$name
  write_file "$folder/vmlinuz" "the image of $build"
  write_file "$folder/pkgbase" linux-nova
  write_file "$folder/kernel/drivers/net/wireless/intel/iwlwifi/iwlwifi.ko.zst" "iwlwifi of $build"
  write_file "$folder/kernel/fs/btrfs/btrfs.ko.zst" "btrfs of $build"
  write_file "$folder/kernel/only-$build.ko.zst" "only in $build"
  write_file "$SCRATCH/names/$build" "$name"
}

name_of() { cat "$SCRATCH/names/$1"; }

# A build's files written in, and what depmod writes beside them, which is
# no package's.
install_build() { # build
  cp -a "$SCRATCH/pkg/$1/." "$ROOT/"
  write_file "$ROOT/usr/lib/modules/$(name_of "$1")/modules.dep" "the modules of $1"
}

# pacman's upgrade of linux-nova between the hooks: the old build's files
# that the new one does not have are removed, then each of its folders that
# is left empty, and the new build's files are written, over any of the same
# path.
transaction() { # from-build to-build running-release
  local file dir
  modules_hook pre "$3"
  while IFS= read -r -d '' file; do
    [[ -e $SCRATCH/pkg/$2/$file ]] || rm -- "$ROOT/$file"
  done < <(cd "$SCRATCH/pkg/$1" && find . -type f -print0)
  while IFS= read -r -d '' dir; do
    rmdir -- "$ROOT/$dir" 2>/dev/null || true
  done < <(cd "$SCRATCH/pkg/$1" && find ./usr/lib/modules -mindepth 1 -depth -type d -print0)
  install_build "$2"
  modules_hook post "$3"
}

# An update from one build to another while a third, or the first, runs:
# afterwards the running kernel's folder is as it was, its own build's
# modules and nothing else, and the new build's has the new build's.
update() { # from-build to-build running-build
  local running new
  running=$(name_of "$3")
  new=$(name_of "$2")
  rm -rf "$SCRATCH/before"
  cp -a "$ROOT/usr/lib/modules/$running" "$SCRATCH/before"
  transaction "$1" "$2" "$running"
  diff -r "$SCRATCH/before" "$ROOT/usr/lib/modules/$running"
  diff -r -x modules.dep "$SCRATCH/pkg/$2/usr/lib/modules/$new" "$ROOT/usr/lib/modules/$new"
  [ ! -e "$ROOT/usr/lib/modules/backup" ]
}

# The restart into a build: linux-modules-cleanup.service moves away every
# folder that is neither the running kernel's nor a package's.
restart_into() { # build
  local folder
  for folder in "$ROOT"/usr/lib/modules/*/; do
    folder=${folder%/}
    [[ ${folder##*/} == "$(name_of "$1")" ]] || rm -r -- "$folder"
  done
}

@test "the running kernel keeps its own modules until the restart, through each kind of update" {
  need_rsync
  ROOT=$SCRATCH/root
  mkdir -p "$ROOT/usr/lib/modules"
  # The build running now, of Arch's naming, then the first of Nova's, a
  # rebuild, Arch's next revision of the release, and the next release.
  build_package 7.3.6.arch1 1 7.3.6-arch1-1-nova
  build_package 7.3.6.arch1 2
  build_package 7.3.6.arch1 3
  build_package 7.3.6.arch2 1
  build_package 7.3.7.arch1 1
  [ "$(name_of 7.3.6.arch1-2)" = 7.3.6-arch-nova ]
  [ "$(name_of 7.3.6.arch1-3)" = 7.3.6-arch-3-nova ]
  [ "$(name_of 7.3.6.arch2-1)" = 7.3.6-arch2-nova ]
  [ "$(name_of 7.3.7.arch1-1)" = 7.3.7-arch-nova ]
  install_build 7.3.6.arch1-1
  update 7.3.6.arch1-1 7.3.6.arch1-2 7.3.6.arch1-1
  restart_into 7.3.6.arch1-2
  update 7.3.6.arch1-2 7.3.6.arch1-3 7.3.6.arch1-2
  restart_into 7.3.6.arch1-3
  update 7.3.6.arch1-3 7.3.6.arch2-1 7.3.6.arch1-3
  # Two updates before a restart: the folder kept by the first is no
  # package's, and the second leaves it as it is.
  update 7.3.6.arch2-1 7.3.7.arch1-1 7.3.6.arch1-3
  restart_into 7.3.7.arch1-1
  [ "$(ls "$ROOT/usr/lib/modules")" = 7.3.7-arch-nova ]
}

# The same update between two builds of one name, as a name without the
# build number in every build would give them: the running kernel's folder
# has the new build's modules, with the old build's only where the new has
# none of the same name. The test above would see it.
@test "two builds of one name would leave the running kernel the new build's modules" {
  need_rsync
  ROOT=$SCRATCH/root
  mkdir -p "$ROOT/usr/lib/modules"
  build_package 7.3.6.arch1 2 7.3.6-arch-nova
  build_package 7.3.6.arch1 3 7.3.6-arch-nova
  install_build 7.3.6.arch1-2
  transaction 7.3.6.arch1-2 7.3.6.arch1-3 7.3.6-arch-nova
  local folder=$ROOT/usr/lib/modules/7.3.6-arch-nova
  [ "$(<"$folder/vmlinuz")" = 'the image of 7.3.6.arch1-3' ]
  [ "$(<"$folder/kernel/fs/btrfs/btrfs.ko.zst")" = 'btrfs of 7.3.6.arch1-3' ]
  [ -e "$folder/kernel/only-7.3.6.arch1-2.ko.zst" ]
  [ -e "$folder/kernel/only-7.3.6.arch1-3.ko.zst" ]
}

# What must tell two builds of one release apart (the same package version
# put in again from a build made by hand) reads the build line of the kernel
# image: one function, in three files that cannot share one (the restart's
# helper, nova update's root half, which may run beside an older or newer
# helper, and the upgrade test's probe, which runs on the release before
# too).
@test "the build line of a kernel image is read by one function, alike in each file that reads it" {
  local file copy first=''
  for file in src/cli/bin/nova-system-restart-needed src/cli/bin/nova-update-apply tests/install/upgrade-probe; do
    copy=$(sed -n '/^image_build() {/,/^}/p' "$REPO_ROOT/$file")
    [ -n "$copy" ]
    [ -n "$first" ] || first=$copy
    [ "$copy" = "$first" ] || { echo "$file: image_build differs"; false; }
  done
  # It reads the line `file` reads, from a stand-in image and from none.
  # shellcheck source=/dev/null
  source <(printf '%s\n' "$first")
  bzimage "$SCRATCH/vmlinuz" '7.3.6-arch-nova (linux-nova@archlinux) #1 SMP PREEMPT_DYNAMIC Thu, 03 Dec 2026 10:00:00 +0000'
  [ "$(image_build "$SCRATCH/vmlinuz")" = '7.3.6-arch-nova (linux-nova@archlinux) #1 SMP PREEMPT_DYNAMIC Thu, 03 Dec 2026 10:00:00 +0000' ]
  write_file "$SCRATCH/other" 'MZ not a bzImage'
  fails image_build "$SCRATCH/other"
  fails image_build "$SCRATCH/missing"
}
