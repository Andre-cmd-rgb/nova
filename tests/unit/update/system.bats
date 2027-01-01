#!/usr/bin/env bats

# The root half of nova update: what it makes of pacman's and Flatpak's words,
# and what it says when something goes wrong. pacman is the real one, on a
# computer of the test's own (computer.bash), but for what needs hooks, which
# it runs in a chroot: there its words are written out.

load ../test_helper
load computer

setup_file() { make_computer; }

setup() {
  setup_scratch
  take_computer
  stub systemd-inhibit 'while [[ $1 == --* ]]; do shift; done; exec "$@"'
  stub getent "echo 'me:x:$(id -u):$(id -g):Me:$HOME:/bin/bash'"
  stub setpriv 'while [[ $1 != -- ]]; do shift; done; shift; echo "$*" >>"$COMPUTER/as-user"; exec "$@"'
}

teardown() { teardown_scratch; }

system() { "$REPO_ROOT/src/update/nova-update-system" "$@"; }
update() { system for "$(id -u)"; }

last() { jq -r "$1" "$NOVA_UPDATE_RUN/last"; }
lines() { jq -r "$1" "$NOVA_UPDATE_RUN/progress"; }

# A pacman that says these lines and exits so, where the real one would be asked to upgrade.
says() { # status line...
  printf '%s\n' "${@:2}" >"$COMPUTER/says"
  mv "$BIN/pacman" "$BIN/pacman.real" 2>/dev/null || true
  stub pacman "[[ \$1 == -Syu ]] || exec $BIN/pacman.real \"\$@\"; cat $COMPUTER/says; exit $1"
}

@test "an upgrade: every step said, in order, and a percentage that only rises" {
  echo 'colour=red' >"$COMPUTER/root/etc/settled.conf"
  update
  [ "$(installed nova)" = 2.1.0-1 ]
  [ "$(installed brushes)" = 3-1 ]
  [ "$(lines .phase | uniq | paste -sd ' ')" = "check install apps done" ] ||
    [ "$(lines .phase | uniq | paste -sd ' ')" = "check download install apps done" ]
  lines .percent | sort -nc
  [ "$(lines .percent | tail -n 1)" = 100 ]
  lines .text | grep -x "Installing 6 of 6: .*"
  # The person's own file is kept, and the new one named.
  [ "$(last '.pacnew | join(" ")')" = "$COMPUTER/root/etc/settled.conf.pacnew" ]
  [ "$(last .text)" = "6 packages updated." ]
  [ "$(last .restart)" = false ]
  [ "$(tail -n 1 "$NOVA_UPDATE_RUN/progress")" = "$(cat "$NOVA_UPDATE_RUN/last")" ]
  # What nova-update-run looks for.
  [[ $(cat "$NOVA_UPDATE_RUN/last") == '{"phase":"done"'* ]]
}

@test "all of it is on the disk before it is called done" {
  stub sync 'echo "$*, $(tail -n 1 "$NOVA_UPDATE_RUN/progress" | jq -r .phase)" >>"$COMPUTER/synced"'
  update
  [ "$(last .phase)" = "done" ]
  grep -qx -- '-f / /var, \(install\|finish\)' "$COMPUTER/synced"
  [ "$(grep -- '-f / /var' "$COMPUTER/synced" | tail -n 1)" = '-f / /var, apps' ]
}

# Cachy-Update did it on a CachyOS, which Nova keeps out of its session.
@test "after an update three versions of each package are kept, and no more; after a failed one all are" {
  stub paccache 'echo "paccache $*" >>"$COMPUTER/trimmed"'
  says 1 'error: failed to synchronize all databases (no servers configured for repository)'
  run update
  [ ! -e "$COMPUTER/trimmed" ]
  mv "$BIN/pacman.real" "$BIN/pacman"
  update
  [ "$(last .phase)" = "done" ]
  [ "$(cat "$COMPUTER/trimmed")" = "paccache -rqk3 -c $COMPUTER/cache" ]
}

@test "nothing to install" {
  pacman -Syu --noconfirm >/dev/null
  update
  [ "$(last .text)" = "Everything is up to date." ]
}

@test "a restart that is needed is said" {
  stub nova-update-restart-needed 'echo "The kernel was updated"'
  update
  [ "$(last .text)" = "6 packages updated. Restart to finish." ]
  [ "$(last .restart)" = true ]
}

@test "a download that stops changes nothing, and is said in plain words" {
  rm "$COMPUTER"/repos/cachyos/painter-*.pkg.tar.gz
  fails update
  [ "$(last .phase)" = failed ]
  [ "$(last .text)" = "The download stopped. Check the connection, then try again." ]
  [ "$(last .back)" = "" ]
  [[ $(last .detail) == *painter* ]]
  [ "$(installed nova)" = 2.0.0-1 ]
}

@test "servers that do not answer" {
  rm -r "$COMPUTER/repos"
  fails update
  [ "$(last .text)" = "The download stopped. Check the connection, then try again." ]
}

@test "Nova's server gone does not hold up the updates of CachyOS" {
  pacman -Sy --noconfirm nova >/dev/null
  sed -i "s|^Server = .*/repos/nova$|Include = $COMPUTER/nova-mirrorlist|" "$COMPUTER/pacman.conf"
  (source <(sed '$d' "$REPO_ROOT/install.sh") && site=file://$COMPUTER/repos/nova && servers) >"$COMPUTER/nova-mirrorlist"
  rm -r "$COMPUTER/repos/nova"
  update
  [ "$(last .phase)" = done ]
  [ "$(installed painter)" = 1:1.1-2 ]
}

@test "a file in the way is named" {
  write_file "$COMPUTER/root/usr/share/painter.bin" mine
  fails update
  [ "$(last .text)" = "Files are in the way of the new packages. Move them away, or remove the package they belong to, then try again." ]
  [[ $(last .detail) == *"usr/share/painter.bin exists in filesystem"* ]]
  [ "$(cat "$COMPUTER/root/usr/share/painter.bin")" = mine ]
}

@test "servers half way through a change" {
  package "$COMPUTER/repos/cachyos" painter 1:1.2-1 'depend = brushes>=4'
  repo-add -q "$COMPUTER/repos/cachyos/cachyos.db.tar.gz" "$COMPUTER/repos/cachyos/painter-1:1.2-1-any.pkg.tar.gz" >/dev/null
  fails update
  [ "$(last .text)" = "The package servers are half way through a change. Try again in a few hours." ]
  [[ $(last .detail) == *brushes* ]]
}

@test "packages that exclude one another are left to the person" {
  package "$COMPUTER/repos/cachyos" brushes 4-1 'conflict = steady'
  repo-add -q "$COMPUTER/repos/cachyos/cachyos.db.tar.gz" "$COMPUTER/repos/cachyos/brushes-4-1-any.pkg.tar.gz" >/dev/null
  fails update
  [[ $(last .text) == "Two packages do not go together"* ]]
  [[ $(last .detail) == *steady* ]]
  [ "$(installed steady)" = 1.0-1 ]
}

@test "a package of the person's own that holds the update back is named" {
  package "$SCRATCH/own" hobby 1-1 'depend = settled=1.0'
  pacman -U --noconfirm "$SCRATCH"/own/*.pkg.tar.gz >/dev/null
  fails update
  [ "$(last .text)" = "hobby, which is not from the package servers, does not fit the new packages. Update or remove it, then try again." ]
  [[ $(last .detail) == *"breaks dependency 'settled=1.0' required by hobby"* ]]
}

@test "a lock left by a power cut is taken away, and one in use is not" {
  touch "$COMPUTER/db/db.lck"
  exec 5<"$COMPUTER/db/db.lck"
  fails update
  [ "$(last .text)" = "Another program is installing packages. Try again when it is done." ]
  [ -e "$COMPUTER/db/db.lck" ]
  exec 5<&-
  update
  [ "$(last .phase)" = done ]
}

@test "an update cut off is finished: its packages are installed again, whole" {
  cut_off
  update
  [ "$(last .phase)" = done ]
  [ "$(last .text)" = "2 packages updated." ]
  [ -s "$COMPUTER/root/usr/share/painter.bin" ]
  grep -qx usr/share/painter.bin "$COMPUTER"/db/local/painter-*/files
  pacman -Qkq
  # Once: the next one has nothing to do.
  [ ! -e "$NOVA_UPDATE_UNFINISHED" ]
  update
  [ "$(last .text)" = "Everything is up to date." ]
}

@test "and it is finished without a network, from what was downloaded" {
  cut_off
  rm -r "$COMPUTER"/repos/*
  update
  [ "$(last .text)" = "2 packages updated." ]
  [ -s "$COMPUTER/root/usr/share/painter.bin" ]
  pacman -Qkq
  [ ! -e "$NOVA_UPDATE_UNFINISHED" ]
}

@test "nor is a server waited for where there is no way out" {
  cut_off
  stub ip ''
  mv "$BIN/pacman" "$BIN/pacman.real"
  stub pacman "[[ \$1 != -Sy* ]] || touch '$COMPUTER/asked'; exec $BIN/pacman.real \"\$@\""
  update
  [ "$(last .text)" = "2 packages updated." ]
  [ ! -e "$COMPUTER/asked" ]
}

@test "what was downloaded is on the disk before anything is installed" {
  stub sync 'echo "$*" >>"$COMPUTER/synced"; [[ -n $(pacman -Qq brushes 2>/dev/null) ]] || echo "before" >>"$COMPUTER/synced"'
  says 0 ':: Retrieving packages...' 'checking keyring...' ':: Processing package changes...' 'upgrading linux-test...'
  update
  grep -A1 -xF -- "-f $(pacman-conf CacheDir | sed 's,/$,,')" "$COMPUTER/synced" | grep -qx before
}

# The kernel that is in the boot menu, in $old, with a driver of another package's.
older_kernel() {
  export NOVA_MODULES_DIR=$COMPUTER/root/usr/lib/modules
  old=$NOVA_MODULES_DIR/7.4.0
  write_file "$old/kernel/fs/vfat.ko" vfat
  write_file "$old/modules.order" order
  write_file "$old/pkgbase" linux-test
  write_file "$old/vmlinuz" kernel
  printf '%s\n' %FILES% usr/ usr/lib/ usr/lib/modules/{,7.4.0/{,kernel/{,fs/{,vfat.ko}},modules.order,pkgbase,vmlinuz}} >"$COMPUTER/db/local/linux-test-7.4.0-1/files"
  # depmod's, which no package has.
  write_file "$old/modules.dep" dep
}

@test "at no moment is the kernel in the boot menu without its modules" {
  older_kernel
  # What pacman takes away is not put back here, which comes a moment later.
  stub cp 'exit 1'
  mv "$BIN/pacman" "$BIN/pacman.real"
  stub pacman "$BIN/pacman.real \"\$@\" || exit; [[ \$1 != -Syu ]]"
  fails update
  [ "$(installed linux-test)" = 7.4.1-1 ]
  [ "$(cat "$old/kernel/fs/vfat.ko")" = vfat ]
  [ -e "$old/modules.order" ]
  [ ! -e "$old/pkgbase" ]
}

@test "one that was cut off while it was unpacked is replaced where it is" {
  write_file "$FILES/linux-test/usr/lib/modules/7.4.1/kernel/fs/vfat.ko" vfat
  write_file "$FILES/linux-test/usr/lib/modules/7.4.1/pkgbase" linux-test
  package "$COMPUTER/repos/cachyos" linux-test 7.4.1-1
  rm -r "$FILES/linux-test"
  repo-add -q "$COMPUTER/repos/cachyos/cachyos.db.tar.gz" "$COMPUTER/repos/cachyos/linux-test-7.4.1-1-any.pkg.tar.gz" >/dev/null
  export NOVA_MODULES_DIR=$COMPUTER/root/usr/lib/modules
  pacman -Syu --noconfirm >/dev/null
  : >"$NOVA_MODULES_DIR/7.4.1/kernel/fs/vfat.ko"
  write_file "$NOVA_UPDATE_UNFINISHED" $'linux-test\n'
  update
  [ "$(last .phase)" = done ]
  [ "$(cd "$NOVA_MODULES_DIR" && find . -type f | sort | xargs)" = './7.4.1/kernel/fs/vfat.ko ./7.4.1/pkgbase' ]
  [ "$(cat "$NOVA_MODULES_DIR/7.4.1/kernel/fs/vfat.ko")" = vfat ]
}

@test "the kernel in the boot menu keeps its modules until the new one is there" {
  older_kernel
  # Cut off after the packages, before the hooks.
  mv "$BIN/pacman" "$BIN/pacman.real"
  stub pacman "$BIN/pacman.real \"\$@\" || exit; [[ \$1 != -Syu || ! -e $COMPUTER/cut ]]"
  : >"$COMPUTER/cut"
  fails update
  [ "$(installed linux-test)" = 7.4.1-1 ]
  [ "$(cat "$old/kernel/fs/vfat.ko")" = vfat ]
  [ -e "$old/modules.dep" ]
  # Nothing takes it for a kernel that is installed.
  [ ! -e "$old/pkgbase" ]
  [ ! -e "$old/vmlinuz" ]
  rm "$COMPUTER/cut"
  update
  [ "$(last .phase)" = done ]
  [ ! -e "$old" ]
  [ ! -e "$NOVA_MODULES_DIR/.held" ]
}

@test "the snapshot taken after an update has none that was cut off in it" {
  says 0 ':: Processing package changes...' 'upgrading linux-test...' ':: Running post-transaction hooks...' \
    '(1/2) Updating linux initcpios...' '(2/2) Performing snapper post snapshots for the following configurations...' '==> root: 42'
  stub pacman "[[ \$1 == -Syu ]] || exec $BIN/pacman.real \"\$@\"
    while IFS= read -r line; do
      echo \"\$line\"; sleep 0.5
      echo \"\$line \$(cat '$NOVA_UPDATE_UNFINISHED')\" >>'$COMPUTER/seen'
    done <'$COMPUTER/says'"
  update
  grep -qx '(1/2) Updating linux initcpios... linux-test' "$COMPUTER/seen"
  grep -qx '(2/2) Performing snapper post snapshots.* ' "$COMPUTER/seen"
}

@test "a new kernel's modules are on the disk before it is in the boot menu" {
  stub sync 'echo "$*, $(tail -n 1 "$NOVA_UPDATE_RUN/progress" | jq -r .text)" >>"$COMPUTER/synced"'
  says 0 ':: Processing package changes...' 'upgrading linux-test...' ':: Running post-transaction hooks...' \
    '(1/2) Updating module dependencies...' '(2/2) Updating linux initcpios...'
  update
  grep -qxF -- "-f $NOVA_MODULES_DIR, Updating module dependencies" "$COMPUTER/synced"
}

@test "a package cut off by another program stops no update, and is put on again" {
  cut_off
  rm "$NOVA_UPDATE_UNFINISHED"
  update
  [ "$(last .text)" = "1 package updated." ]
  [ -s "$COMPUTER/root/usr/share/painter.bin" ]
  pacman -Qkq
  [ ! -e "$NOVA_UPDATE_UNFINISHED" ]
}

@test "finishing one takes no file of the person's that is in the way of another package" {
  cut_off
  write_file "$FILES/steady/usr/share/steady" theirs
  package "$COMPUTER/repos/cachyos" steady 1.2-1
  rm -r "$FILES/steady"
  repo-add -q "$COMPUTER/repos/cachyos/cachyos.db.tar.gz" "$COMPUTER/repos/cachyos/steady-1.2-1-any.pkg.tar.gz" >/dev/null
  # Newer than the one fetched a moment ago, or pacman keeps that.
  touch -d '+1 minute' "$COMPUTER/repos/cachyos/cachyos.db.tar.gz"
  write_file "$COMPUTER/root/usr/share/steady" mine
  fails update
  [[ $(last .detail) == *"usr/share/steady exists in filesystem"* ]]
  [ "$(cat "$COMPUTER/root/usr/share/steady")" = mine ]
  [ -s "$NOVA_UPDATE_UNFINISHED" ]
}

@test "nothing is written over where nothing was cut off" {
  local name
  for name in daemon steady; do
    write_file "$FILES/$name/usr/share/both" "$name"
    package "$COMPUTER/repos/cachyos" "$name" 1.3-1
    rm "$FILES/$name/usr/share/both"
    repo-add -q "$COMPUTER/repos/cachyos/cachyos.db.tar.gz" "$COMPUTER/repos/cachyos/$name-1.3-1-any.pkg.tar.gz" >/dev/null
  done
  fails update
  [[ $(last .detail) == *"usr/share/both exists in both "* ]]
  [ ! -e "$COMPUTER/root/usr/share/both" ]
}

@test "what a failed update began with is kept for the next one" {
  says 1 'Packages (2) settled-1.1-1 nova-2.1.0-1' ':: Processing package changes...' 'upgrading settled...' \
    'error: problem occurred while upgrading settled'
  fails update
  [ "$(cat "$NOVA_UPDATE_UNFINISHED")" = settled ]
}

@test "a package list spoiled by a page of a hotel's network is fetched anew" {
  pacman -Sy >/dev/null
  echo '<html>Please sign in</html>' >"$COMPUTER/db/sync/cachyos.db"
  update
  [ "$(last .phase)" = done ]
  [ "$(installed painter)" = 1:1.1-2 ]
}

@test "a package list that the power cut short is fetched anew, and nothing installed without it" {
  cut_off
  local size list=$COMPUTER/db/sync/cachyos.db
  cp "$list" "$COMPUTER/whole"
  mv "$COMPUTER/repos/cachyos" "$COMPUTER/away"
  for size in 0 200 -40; do
    head -c "$size" "$COMPUTER/whole" >"$list"
    fails update
    [ "$(last .text)" = "The download stopped. Check the connection, then try again." ]
    [ -s "$NOVA_UPDATE_UNFINISHED" ]
  done
  mv "$COMPUTER/away" "$COMPUTER/repos/cachyos"
  update
  [ "$(last .phase)" = done ]
  [ -s "$COMPUTER/root/usr/share/painter.bin" ]
  pacman -Qkq
}

@test "a hook that fails after the upgrade: its name, and how to go back" {
  stub limine-snapper-sync ''
  says 0 'Packages (2) a-1-1  b-1-1' 'Total Download Size:   8.00 MiB' ':: Retrieving packages...' \
    'checking keyring...' ':: Running pre-transaction hooks...' '(1/1) Performing snapper pre snapshots for the following configurations...' \
    '==> root: 41' ':: Processing package changes...' 'upgrading a...' 'installing b...' \
    ':: Running post-transaction hooks...' '(1/3) Arming ConditionNeedsUpdate...' '(2/3) Building the boot image...' \
    'error: command failed to execute correctly' '(3/3) Performing snapper post snapshots for the following configurations...' '==> root: 42'
  update
  [ "$(last .text)" = "2 packages updated, but this step failed: Building the boot image." ]
  [ "$(last .back)" = "To go back, restart, open Snapshots in the boot menu and choose number 41." ]
  [ "$(last .phase)" = done ]
  lines .text | grep -x "Taking a snapshot"
  lines .text | grep -x "Installing 2 of 2: b"
  # Between the packages and the apps.
  [ "$(lines 'select(.text == "Building the boot image") | "\(.phase) \(.percent)"')" = "finish 90" ]
}

@test "a failure half way: what pacman said, and how to go back" {
  says 1 'Packages (1) a-1-1' '==> root: 7' ':: Processing package changes...' 'upgrading a...' \
    'error: could not extract /usr/lib/"a" (Input/output error)' 'error: problem occurred while upgrading a'
  fails update
  [ "$(last .text)" = "pacman stopped: problem occurred while upgrading a." ]
  [[ $(last .detail) == *'/usr/lib/"a" (Input/output error)'* ]]
  [ "$(last .back)" = "Snapshot 7 was taken before the update." ]
}

@test "a server skipped on the way is not why the installing failed" {
  says 1 'Packages (1) a-1-1' ':: Retrieving packages...' \
    "error: failed retrieving file 'a-1-1-any.pkg.tar.zst' from mirror.example.org : Connection timed out" \
    ':: Processing package changes...' 'upgrading a...' 'error: problem occurred while upgrading a' \
    'error: failed to commit transaction (transaction aborted)'
  fails update
  [ "$(last .text)" = "pacman stopped: failed to commit transaction (transaction aborted)." ]
}

@test "a disk that fills up during the download is no trouble with the network" {
  says 1 'Packages (1) a-1-1' ':: Retrieving packages...' \
    "error: failed retrieving file 'a-1-1-any.pkg.tar.zst' from mirror.example.org : Failure writing output to destination, passed 16384 returned 0" \
    'error: failed to commit transaction (failed to retrieve some files)'
  fails update
  [ "$(last .text)" = "There is not enough space on the disk. Free some, then try again." ]
}

@test "a packager's key that is not known yet: the keyrings first, then once more" {
  says 1 'error: a: signature from "B" is unknown trust' 'error: failed to commit transaction (invalid or corrupted package)'
  stub pacman "case \$1 in
    -Syu) [[ ! -e $COMPUTER/keys ]] || { echo 'Packages (1) a-1-1'; echo 'upgrading a...'; exit 0; }; cat $COMPUTER/says; exit 1 ;;
    -Qq) echo archlinux-keyring ;;
    -Sy) [[ \$* == *' archlinux-keyring' ]] && touch $COMPUTER/keys ;;
  esac"
  update
  [ "$(last .text)" = "1 package updated." ]
  rm "$COMPUTER/keys"
  stub pacman "[[ \$1 == -Syu ]] && cat $COMPUTER/says; exit 1"
  fails update
  [ "$(last .text)" = "A package could not be verified. Try again in a few hours." ]
}

@test "nor one whose key the key servers do not give either" {
  says 1 'error: key "F4A617F51C9D1FA3" could not be imported' 'error: required key missing from keyring' \
    'error: failed to commit transaction (unexpected error)'
  stub pacman "case \$1 in
    -Syu) [[ ! -e $COMPUTER/keys ]] || { echo 'Packages (1) a-1-1'; echo 'upgrading a...'; exit 0; }; cat $COMPUTER/says; exit 1 ;;
    -Qq) echo archlinux-keyring ;;
    -Sy) touch $COMPUTER/keys ;;
  esac"
  update
  [ "$(last .text)" = "1 package updated." ]
}

@test "Flatpak's apps, the system's and the person's, with the graphics drivers they need" {
  mkdir -p "$HOME/.local/share/flatpak/repo"
  stub flatpak 'echo "$FLATPAK_GL_DRIVERS" >>"$COMPUTER/drivers"
    [[ $* == *--user* ]] || exit 0
    echo "Updating app/org.example.Draw/x86_64/stable"; echo "Updating runtime/org.example.Platform/x86_64/24.08"'
  says 0 ' there is nothing to do'
  update
  [ "$(last .text)" = "2 Flatpaks updated." ]
  lines .text | grep -x "Updating org.example.Draw"
  grep -x "default:host\|.*:default:host" "$COMPUTER/drivers"
  grep -- "XDG_RUNTIME_DIR=/run/user/$(id -u)" "$COMPUTER/as-user"
}

@test "Flatpak's apps that could not be updated are not called up to date" {
  mkdir -p "$HOME/.local/share/flatpak/repo"
  stub flatpak '[[ $* == *--user* ]] || exit 0; echo "error: While pulling: No space left on device"; exit 1'
  says 0 ' there is nothing to do'
  update
  [ "$(last .text)" = "Everything else is up to date, but not every app from Flatpak could be updated." ]
  [[ $(last .detail) == *"No space left on device"* ]]
}

@test "it starts once, as a unit of the system's, for who asked" {
  stub systemctl 'exit 3'
  stub systemd-run 'echo "$*" >>"$COMPUTER/started"'
  PKEXEC_UID=1234 system
  [[ $(cat "$COMPUTER/started") == *"--unit=nova-update "*"/usr/lib/nova/nova-update-system for 1234" ]]
  [ -e "$NOVA_UPDATE_RUN/progress" ]
  # Nobody else can hold it, and so keep updates from starting.
  [ "$(stat -c %a "$NOVA_UPDATE_RUN/lock")" = 600 ]
  [ "$(stat -c %a "$NOVA_UPDATE_RUN/progress")" = 644 ]
  stub systemctl 'exit 0'
  PKEXEC_UID=1234 system
  [ "$(wc -l <"$COMPUTER/started")" -eq 1 ]
}

@test "pkexec can give it no arguments" {
  PKEXEC_UID=1234 run system for 0
  [ "$status" -eq 2 ]
  run system for me
  [ "$status" -eq 2 ]
  run system --help
  [ "$status" -eq 2 ]
  [ ! -e "$NOVA_UPDATE_RUN/progress" ]
}
