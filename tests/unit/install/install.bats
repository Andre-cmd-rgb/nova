#!/usr/bin/env bats

# install.sh as the person who runs it meets it: what it refuses, what it
# says, and that half of it does nothing. What it does as root is tried on a
# whole computer (computer, beside this).

load ../test_helper

setup() {
  setup_scratch
  mkdir "$SCRATCH/bin"
  export CALLS="$SCRATCH/calls"
  : >"$CALLS"
  PATH="$SCRATCH/bin:$PATH"
  stub sudo 'echo "sudo" >>"$CALLS"'
  stub curl 'echo "curl $*" >>"$CALLS"'
  stub pacman 'case "$*" in "-Qq nova") exit 1 ;; esac; exit 1'
  stub pacman-conf 'echo cachyos'
  stub df 'printf "Avail\n 90000M\n"'
  # Each function by itself, without the last line that starts it all.
  source <(sed '$d' "$REPO_ROOT/install.sh")
  set +u
  files=()
}

teardown() { teardown_scratch; }

stub() { # name body
  printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

run_install() { run setsid -w bash "$REPO_ROOT/install.sh" "$@" </dev/null; }

@test "the last line, and only it, starts anything" {
  [ "$(tail -n 1 "$REPO_ROOT/install.sh")" = 'main "$@"' ]
  size=$(stat -c %s "$REPO_ROOT/install.sh")
  for ((cut = 100; cut < size - 11; cut += 331)); do
    head -c "$cut" "$REPO_ROOT/install.sh" | setsid -w bash -s -- --yes >/dev/null 2>&1 || true
  done
  [ ! -s "$CALLS" ]
}

@test "the key it trusts is the one in nova-keyring" {
  [ "$key:4:" = "$(cat "$REPO_ROOT/packaging/nova-keyring/nova-trusted")" ]
  grep -q "$key" "$REPO_ROOT/src/cli/bin/nova-remove"
}

@test "with --yes it asks nothing, and says what it will do in a few lines" {
  run_install --yes
  [ "$status" -eq 0 ]
  [[ $output == *"install Nova and what it needs"* ]]
  [[ $output == *"nova remove"* ]]
  [[ $output != *$'\e'* ]]
  grep -qx sudo "$CALLS"
  [ "$(wc -l <<<"$output")" -le 14 ]
}

@test "a login screen that was taken off, and left its link, is none" {
  stub readlink 'if [[ $1 == -e ]]; then exit 1; fi; echo /usr/lib/systemd/system/sddm.service'
  run_install --yes
  [ "$status" -eq 0 ]
  [[ $output == *"switch on Nova's login screen"* ]]
}

@test "a snapshot is no place for it" {
  export NOVA_CMDLINE=$SCRATCH/cmdline
  echo 'quiet rw rootflags=subvol=/@/.snapshots/8/snapshot root=UUID=1' >"$NOVA_CMDLINE"
  run_install --yes
  [ "$status" -eq 1 ]
  [[ $output == *"This is a snapshot"*limine-snapper-restore* ]]
  fails grep -qx sudo "$CALLS"
}

@test "with nobody to ask it does nothing" {
  run_install
  [ "$status" -eq 1 ]
  [[ $output == *"--yes"* ]]
  fails grep -qx sudo "$CALLS"
}

@test "a password not given changes nothing, and says so" {
  stub sudo 'exit 1'
  run_install --yes
  [ "$status" -eq 1 ]
  [[ $output == *"Nothing was changed."* ]]
}

@test "the password is the only question, where sudo asks for one" {
  stub sudo '[[ $1 != -n ]] || exit 1; echo "sudo $*" | head -n 1 >>"$CALLS"'
  SHELL=/bin/bash run timeout 20 script -qec "bash '$REPO_ROOT/install.sh'" /dev/null </dev/null
  [[ $output != *"Go ahead?"* ]]
  grep -q "^sudo -p   Password for $(id -un) to go ahead, or Ctrl+C:  bash" "$CALLS"
  # Where it asks for none, it is a question of its own.
  stub sudo 'echo "sudo" >>"$CALLS"'
  : >"$CALLS"
  SHELL=/bin/bash run timeout 20 script -qec "bash '$REPO_ROOT/install.sh'" /dev/null <<<n
  [[ $output == *"Go ahead?"* && $output == *"Nothing was changed."* ]]
}

@test "with little left in the battery it asks for the charger, and goes on without" {
  export NOVA_SYS=$SCRATCH/sys
  mkdir -p "$NOVA_SYS/class/power_supply/BAT0"
  echo 24 >"$NOVA_SYS/class/power_supply/BAT0/capacity"
  stub systemd-ac-power 'exit 1'
  run_install --yes
  [[ $output == *"The battery is at 24%: connect the charger"* ]]
  grep -qx sudo "$CALLS"
  : >"$CALLS"
  # Go ahead, and then Enter.
  SHELL=/bin/bash run timeout 20 script -qec "bash '$REPO_ROOT/install.sh'" /dev/null <<<$'y\n'
  [[ $output == *"or press Return to go on"* ]]
  grep -qx sudo "$CALLS"
  echo 31 >"$NOVA_SYS/class/power_supply/BAT0/capacity"
  run_install --yes
  [[ $output != *"The battery"* ]]
  echo 24 >"$NOVA_SYS/class/power_supply/BAT0/capacity"
  stub systemd-ac-power 'exit 0'
  run_install --yes
  [[ $output != *"The battery"* ]]
}

@test "without the network it stops before the password" {
  stub curl 'exit 6'
  run_install --yes
  [ "$status" -eq 1 ]
  [[ $output == *"Is the network on?"* ]]
  fails grep -qx sudo "$CALLS"
}

@test "packages from a clone need no repository, and have to be there" {
  : >"$SCRATCH/nova.pkg.tar.zst"
  run_install --yes --package "$SCRATCH/nova.pkg.tar.zst"
  [ "$status" -eq 0 ]
  [[ $output != *repository* ]]
  fails grep -q curl "$CALLS"
  run_install --yes --package "$SCRATCH/gone.pkg.tar.zst"
  [ "$status" -eq 1 ]
  [[ $output == *"gone.pkg.tar.zst cannot be read"* ]]
}

@test "too little room, another processor and another system are refused" {
  stub df 'printf "Avail\n 1200M\n"'
  run_install --yes
  [ "$status" -eq 1 ]
  [[ $output == *"1200MB is free"* ]]
  stub uname 'echo aarch64'
  run_install --yes
  [ "$status" -eq 1 ]
  [[ $output == *"aarch64"* ]]
  rm "$SCRATCH/bin/uname" "$SCRATCH/bin/df"
  # This computer is a CachyOS: only the last check can tell it from Arch.
  if [[ $(. /etc/os-release && echo "$ID") != cachyos ]]; then
    stub pacman-conf 'echo core'
    run_install --yes
    [ "$status" -eq 1 ]
    [[ $output == *"a desktop for CachyOS"* ]]
  fi
}

@test "the progress line stays one line, and grows from empty to full" {
  live=yes bar='#' wide=28 accent='' soft='' off=''
  [[ $(progress 0 'Downloading, 0 of 9 MB') == $'\r\e[K  ############################  Downloading, 0 of 9 MB' ]]
  accent='<' soft='|' off='>'
  [[ $(progress 50 x) == $'\r\e[K  <##############|##############>  x' ]]
  [[ $(progress 100 x) == $'\r\e[K  <############################|>  x' ]]
}

@test "in a narrow window the line does not wrap" {
  live=yes bar='#' wide=10 accent='<' soft='|' off='>'
  [[ $(progress 50 x) == $'\r\e[K  <#####|#####>  x' ]]
  command -v script >/dev/null || needs "script"
  for columns in 30 50 65 66 120; do
    SHELL=/bin/bash run script -qec "stty cols $columns; TERM=xterm; source <(sed '\$d' '$REPO_ROOT/install.sh'); looks; progress 50 'Installing, 1234 of 1234 packages'" /dev/null
    line=$(sed $'s/\e\\[[0-9;]*[A-Za-z]//g; s/\r//g' <<<"$output")
    ((columns < 38 || ${#line} < columns)) || { echo "$columns: ${#line} wide"; false; }
  done
}

# as_root's part with pacman in it, in a process of its own: what it says goes
# to $SCRATCH/shown, what pacman says to $SCRATCH/log.
transaction_alone() { # command in front...
  : >"$SCRATCH/log"
  stub pacman-conf 'echo /nonexistent/cache'
  "$@" bash -c 'source <(sed "\$d" "$1"); shift
    set -euo pipefail
    echo $$ >"$SCRATCH/pid"
    state=$SCRATCH log=$SCRATCH/log modules=$SCRATCH/modules live="" wide=28 at="" job="" whole=()
    exec 3>"$SCRATCH/shown" >>"$log" 2>&1
    trap "echo ended" EXIT
    trap interrupted INT TERM HUP
    transaction "$@"
    trap - EXIT
    echo well' _ "$REPO_ROOT/install.sh" 5 95 -Su nova/nova
}

@test "however often Ctrl+C is pressed while packages go on, it waits for them" {
  stub pacman 'case "$*" in
      *--print*) echo 1000000 ;;
      *--downloadonly*) ;;
      *) for i in {1..30}; do echo "installing package$i..."; sleep 0.1; done ;;
    esac'
  transaction_alone setsid env --default-signal=INT,TERM,HUP 3>&- &
  for _ in {1..100}; do ! grep -q 'installing package1\.' "$SCRATCH/log" || break; sleep 0.05; done
  # Close together: one in a hundred meets what reads the log just then.
  for _ in {1..400}; do
    kill -INT -- "-$(<"$SCRATCH/pid")" 2>/dev/null || break
    sleep "0.00$((RANDOM % 9 + 1))"
  done
  wait "$!"
  grep -qx 'installing package30...' "$SCRATCH/log"
  [ "$(tail -n 1 "$SCRATCH/log")" = well ]
}

@test "packagers' keys newer than the computer's are fetched, and it goes on" {
  stub pacman 'echo "pacman $*" >>"$CALLS"
    case "$*" in
      *--print*) echo 1000000 ;;
      -Qq*) printf "%s\n" archlinux-keyring cachyos-keyring ;;
      -S\ *) : >"$SCRATCH/keys" ;;
      *--downloadonly*) [[ -e $SCRATCH/keys ]] || { echo "error: bash: signature from \"A <a@b.c>\" is unknown trust"; exit 1; } ;;
    esac'
  transaction_alone env
  [ "$(tail -n 1 "$SCRATCH/log")" = well ]
  grep -qx 'pacman -S --noconfirm --needed archlinux-keyring cachyos-keyring' "$CALLS"
  # Any other failure is one.
  rm "$SCRATCH/keys"
  sed -i 's/signature from.*unknown trust/failed retrieving file/' "$SCRATCH/bin/pacman"
  run transaction_alone env
  [ "$status" -ne 0 ]
  [ ! -e "$SCRATCH/keys" ]
}

@test "what runs pacman as root lets its hooks find CachyOS's mkinitcpio, which writes the boot menu" {
  cd "$REPO_ROOT"
  for program in install.sh src/cli/bin/nova-remove src/apps/bin/nova-apps-apply src/update/nova-update-system; do
    grep -q 'export PATH=[^ ]*/usr/local/bin:[^ ]*/usr/bin' "$program" || { echo "$program"; false; }
  done
}

@test "the boot menu is on the disk while packages go on, and all of it before it is done" {
  stub stat 'if [[ $* == "-f -c %T /boot" ]]; then echo msdos; elif [[ $1 == -f ]]; then echo btrfs; else exec /usr/bin/stat "$@"; fi'
  stub sync 'echo "sync $*" >>"$CALLS"'
  # The snapshots' service is at it still as pacman ends.
  stub pgrep 'if [[ -e $SCRATCH/menu ]]; then echo "the menu is written" >>"$CALLS"; exit 1; fi; : >"$SCRATCH/menu"'
  stub pacman 'case "$*" in
      *--print*) echo 1000000 ;;
      *--downloadonly*) ;;
      *) echo "installing nova..."; sleep 1; echo "pacman is done" >>"$CALLS" ;;
    esac'
  transaction_alone env
  [ "$(tail -n 1 "$SCRATCH/log")" = well ]
  sed '/pacman is done/,$d' "$CALLS" | grep -A1 -x 'sync -f /boot' | grep -qx 'sync /boot'
  [ "$(sed '1,/the menu is written/d' "$CALLS")" = $'sync -f /boot\nsync /boot\nsync -f / /var\nsync -f /boot\nsync /boot' ]
}

@test "the kernel in the boot menu keeps its modules until the new one is there, and through a power cut" {
  modules=$SCRATCH/modules
  mkdir -p "$modules"/{1.old/{kernel,extra},3.own/kernel}
  # The second is another package's, which goes later; the third kernel is the person's own.
  touch "$modules"/1.old/{pkgbase,vmlinuz,modules.dep,kernel/vfat.ko,extra/nvidia.ko} "$modules/3.own/kernel/vfat.ko"
  stub sync 'echo "sync $*" >>"$CALLS"'
  stub pacman 'cd "$SCRATCH/modules"
    case "$*" in
      *--print*) echo 1000000 ;;
      *--downloadonly*) ;;
      *)
        cat "${!#}" >>"$CALLS"
        echo "(1/1) Performing snapper pre snapshots for the following configurations..."
        echo "upgrading linux..."
        rm -r 1.old/{pkgbase,vmlinuz,modules.dep,kernel}
        mkdir -p 2.new/kernel
        touch 2.new/pkgbase
        sleep 1
        echo "packages: $(echo 1.old/* 1.old/*/*)" >>"$CALLS"
        echo "upgrading nvidia..."
        rm -r 1.old/extra
        echo ":: Running post-transaction hooks..."
        echo "(1/2) Updating module dependencies..."
        sleep 1
        echo "(2/2) Updating linux initcpios..."
        echo "hooks: $(echo 1.old/* 1.old/*/*)" >>"$CALLS"
        sleep 1
        echo "pacman is done" >>"$CALLS"
        ;;
    esac'
  transaction_alone env
  [ "$(tail -n 1 "$SCRATCH/log")" = well ]
  # pacman is told to leave what is the kernel's own, and has its own settings too.
  grep -qxF 'NoUpgrade = usr/lib/modules/1.old/kernel/* usr/lib/modules/1.old/modules.*' "$CALLS"
  grep -qxF 'Include = /etc/pacman.conf' "$CALLS"
  # Nothing takes it for a kernel that is installed: no pkgbase, no vmlinuz.
  whole='1.old/extra 1.old/kernel 1.old/modules.dep 1.old/extra/nvidia.ko 1.old/kernel/vfat.ko'
  grep -qxF "packages: $whole" "$CALLS"
  grep -qxF "hooks: $whole" "$CALLS"
  # The new one's are on the disk before the hook that writes the boot menu.
  sed '/^packages:/,/^hooks:/!d' "$CALLS" | grep -qxF "sync -f $modules"
  [ ! -e "$modules/.held" ]
  # All through: only what was held goes.
  let_go
  [ "$(cd "$modules" && echo *)" = '2.new 3.own' ]
}

@test "into a file, each step is a line, once" {
  live='' at=''
  run eval 'progress 1 "Downloading, 1 of 9 MB"; progress 2 "Downloading, 2 of 9 MB"; progress 50 Finishing'
  [ "$output" = $'  Downloading\n  Finishing' ]
}

@test "the apps it chooses for a computer that has none are optional packages of Nova's" {
  optional=$(bash -c 'source "$1" && printf "%s\n" "${optdepends[@]%%:*}"' _ "$REPO_ROOT/packaging/nova/PKGBUILD")
  apps=$(sed -nE 's/^.*extra\+=\(([^)]+)\).*/\1/p' "$REPO_ROOT/install.sh")
  [ "$(wc -w <<<"$apps")" -ge 5 ]
  for app in $apps; do
    grep -qxF "$app" <<<"$optional" || { echo "$app is no optdepends"; false; }
  done
}

@test "spelling comes in the languages of the computer, where there are words for them" {
  stub pacman 'printf "%s\n" nova hunspell-de hunspell-en_gb hunspell-en_us hunspell-es_es hunspell-fr-classical hunspell-fr-comprehensive hunspell-it'
  export NOVA_LOCALE=$SCRATCH/locale.conf
  spelled() { printf 'LANG=%s\nLC_TIME=%s\nLC_PAPER=ru_RU.UTF-8\n' "$1" "$2" >"$NOVA_LOCALE"; dictionaries | paste -sd' '; }
  [ "$(spelled en_US.UTF-8 it_IT.UTF-8)" = 'hunspell-en_us hunspell-it' ]
  [ "$(spelled '"de_AT.UTF-8"' de_AT.UTF-8)" = hunspell-de ]
  [ "$(spelled fr_FR.UTF-8 es_ES.UTF-8)" = 'hunspell-es_es hunspell-fr-comprehensive' ]
  [ -z "$(spelled C.UTF-8 pt_PT.UTF-8)" ]
}

@test "on the stick it finds the CachyOS on the disk, and no other system" {
  disk=$SCRATCH/disk
  mkdir -p "$disk" "$SCRATCH"/parts/{sda1/etc,sda2,sda3/@home,sda4/@/etc}
  echo 'ID=arch' >"$SCRATCH/parts/sda1/etc/os-release"
  echo 'ID=cachyos' >"$SCRATCH/parts/sda4/@/etc/os-release"
  echo 'UUID=1 / btrfs subvol=/@ 0 0' >"$SCRATCH/parts/sda4/@/etc/fstab"
  stub lsblk 'printf "%s\n" "/dev/sda" "/dev/sda1 ext4" "/dev/sda2 ntfs" "/dev/sda3 btrfs" "/dev/sda4 btrfs" "/dev/sda5 xfs"'
  # One that cannot be mounted is passed over.
  stub mount '[[ -d $SCRATCH/parts/${3##*/} ]] && cp -a "$SCRATCH/parts/${3##*/}/." "$4"'
  stub umount 'find "$1" -mindepth 1 -delete'
  disks=()
  find_disks
  [ "${disks[*]}" = /dev/sda4 ]
  grep -q 'subvol=/@' "$disk.fstab"
}

@test "at the end it says what to do next, and opens the login screen where that can be" {
  modules=$SCRATCH/modules live='' at='' bold='' off='' inside='' console=yes screen=nova
  mkdir -p "$modules/$(uname -r)"
  said() { finished >"$SCRATCH/said"; cat "$SCRATCH/said"; }
  # The kernel is another by now.
  [[ $(said) == *'Type reboot to restart'* ]]
  touch "$modules/$(uname -r)/pkgbase"
  said
  grep -q 'login screen opens now' "$SCRATCH/said"
  [ "$screen" = here ]
  console='' screen=nova
  [[ $(said) == *'Type reboot to restart'* ]]
  screen=SDDM
  [[ $(said) == *'Log out, and choose Nova'* ]]
  inside=yes
  [[ $(said) == *'take the stick out. Then choose Nova'* ]]
  screen=nova
  [[ $(said) == *'take the stick out: it starts with Nova.'* ]]
}
