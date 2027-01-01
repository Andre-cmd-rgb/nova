# A small computer for the update's tests: the real pacman, on a root, a
# database and two repositories (cachyos, nova) in a folder of the test's own.
# Load with `load computer`, after test_helper.

# package <folder> <name> <version> [pkginfo line...]: a package made by hand,
# with what is in $SCRATCH_FILES/<name>, if anything.
package() {
  local folder=$1 name=$2 version=$3 work line
  work=$(mktemp -d "$BATS_FILE_TMPDIR/package.XXXXXX")
  [[ ! -d $FILES/$name ]] || cp -r "$FILES/$name/." "$work"
  {
    printf '%s = %s\n' pkgname "$name" pkgbase "$name" pkgver "$version" pkgdesc Test url http://localhost \
      builddate 1 packager Test size 1000 arch any
    for line in "${@:4}"; do echo "$line"; done
  } >"$work/.PKGINFO"
  mkdir -p "$folder"
  (cd "$work" && bsdtar -czf "$folder/$name-$version-any.pkg.tar.gz" $(ls -A))
}

# file <package> <path> [content]: what the next `package` of it has in it.
file() { write_file "$FILES/$1/$2" "${3:-x}"; }

# In setup_file: the computer as it was installed, and the repositories as
# they are now. What can be updated: nova, an app, a kernel, a library with a
# settings file, and a library one of them newly needs.
make_computer() {
  export FILES=$BATS_FILE_TMPDIR/files MADE=$BATS_FILE_TMPDIR/made
  local old=$BATS_FILE_TMPDIR/old name
  mkdir -p "$MADE"/{root,db,cache,gnupg,hooks,repos/cachyos,repos/nova,bin}
  file painter usr/share/applications/painter.desktop $'[Desktop Entry]\nName=Painter\n'
  file daemon usr/share/applications/daemon.desktop $'[Desktop Entry]\nName=Daemon\nNoDisplay=true\n'
  file settled etc/settled.conf $'colour=blue\n'
  package "$old" nova 2.0.0-1
  package "$old" painter 1:1.0-1
  package "$old" daemon 1.0-1
  package "$old" linux-test 7.4.0-1
  package "$old" settled 1.0-1 'backup = etc/settled.conf'
  package "$old" steady 1.0-1
  head -c 3000000 /dev/urandom >"$FILES/painter/usr/share/painter.bin"
  file settled etc/settled.conf $'colour=green\n'
  package "$MADE/repos/nova" nova 2.1.0-1
  package "$MADE/repos/cachyos" painter 1:1.1-2 'depend = brushes'
  package "$MADE/repos/cachyos" brushes 3-1
  package "$MADE/repos/cachyos" daemon 1.1-1
  package "$MADE/repos/cachyos" linux-test 7.4.1-1
  package "$MADE/repos/cachyos" settled 1.1-1 'backup = etc/settled.conf'
  package "$MADE/repos/cachyos" steady 1.0-1
  for name in cachyos nova; do
    repo-add -q "$MADE/repos/$name/$name.db.tar.gz" "$MADE/repos/$name"/*.pkg.tar.gz >/dev/null
  done
  configure "$MADE"
  PATH="$MADE/bin:$PATH" pacman -U --noconfirm "$old"/*.pkg.tar.gz >/dev/null
  rm -rf "${MADE:?}"/cache/*
}

# The settings pacman is given in <folder>, and the programs that give it them.
configure() {
  printf '%s\n' '[options]' "RootDir = $1/root" "DBPath = $1/db" "CacheDir = $1/cache" "LogFile = $1/pacman.log" \
    "HookDir = $1/hooks" "GPGDir = $1/gnupg" 'Architecture = auto' 'SigLevel = Never' 'DisableSandbox' \
    '[nova]' "Server = file://$1/repos/nova" '[cachyos]' "Server = file://$1/repos/cachyos" >"$1/pacman.conf"
  printf '#!/bin/bash\n[[ -n ${FAKEROOTKEY:-} ]] || as=(fakeroot --)\nexec "${as[@]}" /usr/bin/pacman --config %q "$@"\n' "$1/pacman.conf" >"$1/bin/pacman"
  printf '#!/bin/bash\nexec /usr/bin/pacman-conf --config %q "$@"\n' "$1/pacman.conf" >"$1/bin/pacman-conf"
  chmod +x "$1"/bin/*
}

# In setup: a copy of it for this test, in $COMPUTER, with its programs first
# on the PATH and the network's, the services' and the other package
# managers' as stand-ins that have nothing.
take_computer() {
  local name
  COMPUTER=$SCRATCH/computer BIN=$SCRATCH/computer/bin
  cp -r "$MADE" "$COMPUTER"
  configure "$COMPUTER"
  mkdir "$SCRATCH/home" "$SCRATCH/sys"
  for name in curl paru yay flatpak systemctl nova-update-restart-needed systemd-ac-power nm-online; do stub "$name" 'exit 1'; done
  ln -s "$REPO_ROOT/src/cli/bin/nova-written-out" "$BIN/"
  stub ip 'echo "default via 10.0.2.2 dev eth0"'
  export COMPUTER BIN HOME=$SCRATCH/home NOVA_SYS=$SCRATCH/sys NOVA_PACMAN_LOG=$SCRATCH/computer/pacman.log
  export NOVA_MODULES_DIR=$SCRATCH/modules NOVA_NVIDIA_VERSION_FILE=$SCRATCH/nvidia NOVA_UPDATE_RUN=$SCRATCH/run
  export NOVA_UPDATE_UNFINISHED=$SCRATCH/var/update-unfinished NOVA_PACMAN_CONF=$COMPUTER/pacman.conf
  export PATH="$BIN:$REPO_ROOT/src/update:$PATH" LC_ALL=C.UTF-8
  mkdir "$NOVA_UPDATE_RUN"
}

stub() { # name script
  printf '#!/bin/bash\n%s\n' "$2" >"$BIN/$1"
  chmod +x "$BIN/$1"
}

# What the servers have from now on. pacman fetches a list again only when it
# is newer by a second.
offer() { # name version
  package "$COMPUTER/repos/cachyos" "$@"
  repo-add -q "$COMPUTER/repos/cachyos/cachyos.db.tar.gz" "$COMPUTER/repos/cachyos/$1-$2-any.pkg.tar.gz" >/dev/null
  touch -d "@$((EPOCHSECONDS + ++offers))" "$COMPUTER/repos/cachyos/cachyos.db.tar.gz"
}

installed() { pacman -Q "$1" | cut -d ' ' -f 2; }

# The power went while `painter` was unpacked, the last of an update: its
# files are there, and the database has no more than its name.
cut_off() {
  pacman -Syu --noconfirm >/dev/null
  rm "$COMPUTER"/db/local/painter-*/{desc,files}
  rm "$COMPUTER/root/usr/share/painter.bin"
  write_file "$NOVA_UPDATE_UNFINISHED" $'settled\npainter\ngone-since\n'
}
