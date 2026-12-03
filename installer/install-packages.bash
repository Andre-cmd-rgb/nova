# shellcheck shell=bash
# installer/install-packages.bash: where the packages come from (the stick,
# or the release's Arch snapshot and [nova] repository), that every one is
# there before the disk is erased, and pacstrap installing them.
# Sourced by nova-install, never run.

# --------------------------------------------------------- the release and repos

# A string value from release.toml: key = "value"
release_value() {
  sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*\"\\([^\"]*\\)\"[[:space:]]*\$/\\1/p" "$RELEASE_FILE" | awk 'NR == 1'
}

offline_repo_ready() {
  [[ -r $OFFLINE_REPO/nova-offline.db ]]
}

# Whether a package this computer needs beyond the stick's set is one the
# stick does not carry (an older stick, made before the package joined the
# set): then the release's Arch snapshot, which the stick was made from,
# comes after the stick's repository, online. Set from stick_lacks.
ONLINE_TOO=0

# Whether any package comes from the internet: then every one is looked up
# there before the disk is erased (packages_available), a step the progress
# view has a row for.
packages_online() {
  ! offline_repo_ready || ((ONLINE_TOO))
}

# Whether pacman finds any of the packages, or what they need, missing from
# the stick's repository alone. Read from its database, as the account it
# runs as: nothing is installed.
stick_lacks() { # package...
  (($#)) || return 1
  local dir status=1
  dir=$(mktemp -d -t nova-stick.XXXXXX)
  mkdir "$dir/sync"
  cp -- "$OFFLINE_REPO/nova-offline.db" "$dir/sync/nova-offline.db"
  printf '[options]\nArchitecture = auto\nSigLevel = Never\n\n[nova-offline]\nServer = file://%s\n' "$OFFLINE_REPO" >"$dir/pacman.conf"
  logged pacman --config "$dir/pacman.conf" --dbpath "$dir" --logfile /dev/null -Sp --print-format %n -- "$@" ||
    status=0
  rm -rf -- "$dir"
  return "$status"
}

# The pacman.conf pacstrap uses. Offline, one repository on the stick holds
# every package; online, the same repositories the installed system will use.
# With ONLINE_TOO, the stick's first, so that only what it lacks is
# downloaded, then the Arch snapshot: not the release's [nova], which may not
# be published while its stick is tested, and whose packages the stick has.
# The stick's repository is one of pacman's caches as well, after the new
# system's (which pacstrap names): its packages are read where they are, each
# with its signature beside it, rather than copied onto the new disk first,
# which took a minute and a half of an install's five (2026-12-02).
# A directory of hooks, when given, comes after pacman's own: a hook there of
# the same name as a package's replaces it, and one linked to /dev/null masks
# it.
pacstrap_conf() { # arch-date nova-repo [hook-directory]
  local arch_date=$1 nova_repo=$2 hooks=${3:-}
  cat <<EOF
[options]
Architecture = auto
SigLevel = Required DatabaseOptional
LocalFileSigLevel = Optional
ParallelDownloads = 5
EOF
  ! offline_repo_ready || printf 'CacheDir = %s/\n' "$OFFLINE_REPO"
  [[ -z $hooks ]] || printf 'HookDir = /etc/pacman.d/hooks/\nHookDir = %s/\n' "$hooks"
  if offline_repo_ready; then
    printf '\n[nova-offline]\nServer = file://%s\n' "$OFFLINE_REPO"
  else
    printf '\n[nova]\nSigLevel = Required\nServer = %s\n' "$nova_repo"
  fi
  if ! offline_repo_ready || ((ONLINE_TOO)); then
    local repo
    for repo in core extra multilib; do
      # shellcheck disable=SC2016 # $arch is pacman's to expand
      printf '\n[%s]\nServer = https://archive.archlinux.org/repos/%s/$repo/os/$arch\n' "$repo" "$arch_date"
    done
  fi
}

# Online, every package comes from the release's Arch snapshot and its own
# repository. Both are asked for their lists, and the whole set looked up in
# them, before the disk is erased: an outage of either, or a package neither
# has, stops the install with the disk as it was. The packages themselves are
# fetched after, onto the new disk (there is nowhere else with room for
# them), so a network that goes then leaves the install to be run again.
# Nothing is installed from this, so signatures are left to pacstrap. From the
# stick alone, nothing needs asking; with ONLINE_TOO, the stick and the
# snapshot are asked together.
packages_available() { # kernel arch_date nova_repo [package...]
  local kernel=$1 arch_date=$2 nova_repo=$3 dir status=0 list
  local -a packages
  packages_online || return 0
  list=$(package_set "$kernel" "${@:4}") || return 1
  mapfile -t packages <<<"$list"
  dir=$(mktemp -d /tmp/nova-preflight.XXXXXX)
  mkdir "$dir/db"
  pacstrap_conf "$arch_date" "$nova_repo" | sed 's/^SigLevel = .*/SigLevel = Never/' >"$dir/pacman.conf"
  logged pacman --config "$dir/pacman.conf" --dbpath "$dir/db" --logfile /dev/null -Sy &&
    logged pacman --config "$dir/pacman.conf" --dbpath "$dir/db" --logfile /dev/null -Sp --print-format %n "${packages[@]}" ||
    status=$?
  rm -rf -- "$dir"
  return "$status"
}

# Hooks of the packages' that pacstrap leaves to install_bootloader, which
# does what they do once, with everything in place. pacstrap runs pacman from
# the live system, which takes the new system's hooks under /usr but not its
# /etc/pacman.d/hooks, where limine-entry-tool replaces mkinitcpio's: so in
# pacstrap mkinitcpio's own runs, and builds a plain initramfs for each
# kernel, and copies each vmlinuz to /boot, that nothing boots and nothing
# updates again. Limine boots the UKIs that limine-update builds in
# install_bootloader, from /usr/lib/modules, and the installed system's
# kernel updates run limine-entry-tool's. Limine's own deploys Limine and
# adds its firmware entry, which limine-install does again there.
PACSTRAP_MASKED=(90-mkinitcpio-install.hook 80-limine-efi-deploy.hook)

install_packages() { # kernel arch_date nova_repo [package...]
  local kernel=$1 arch_date=$2 nova_repo=$3 conf hooks hook list
  # Checked before the disk was erased (nova-install); again here, as this
  # is what goes in.
  list=$(package_set "$kernel" "${@:4}") ||
    die "could not tell which packages this computer needs; the log is in $LOG"
  conf=$(mktemp /tmp/nova-pacstrap.XXXXXX.conf)
  hooks=$(mktemp -d /tmp/nova-pacstrap-hooks.XXXXXX)
  for hook in "${PACSTRAP_MASKED[@]}"; do ln -s /dev/null "$hooks/$hook"; done
  pacstrap_conf "$arch_date" "$nova_repo" "$hooks" >"$conf"
  say "Installing the packages"
  mapfile -t packages <<<"$list"
  local from="the internet"
  ! offline_repo_ready || from="the stick"
  ((!ONLINE_TOO)) || from="the stick and the internet"
  info "${#packages[@]} packages, from $from"
  # pacstrap's lines go through pacstrap_feed: to the log, and as parts and
  # counts to the progress view, or without one to the terminal. The kernels'
  # boot check is skipped: Limine is not installed yet, and install_bootloader
  # checks once it is. So are snap-pac's snapshots: snapper has no
  # configuration until configure_snapper, and the first snapshot is the
  # installed system's.
  # A network that drops for a moment fails a download: pacstrap is run again,
  # up to three times in all, and what it fetched is in the target's package
  # cache already, so it carries on where it stopped. Its input is empty:
  # pacman asks nothing of an install, and nobody would see it if it did.
  local status try
  for try in 1 2 3; do
    status=0
    printf '+ pacstrap -C %s -K %s %s\n' "$conf" "$TARGET" "${packages[*]}" >>"$LOG"
    NOVA_BOOT_CHECK=skip SNAP_PAC_SKIP=y pacstrap -C "$conf" -K "$TARGET" "${packages[@]}" </dev/null 2>&1 | pacstrap_feed ||
      status=$?
    ((status != 0 && try < 3)) || break
    warn "pacstrap failed; trying again in $((try * 10)) seconds"
    sleep "$((try * 10))"
  done
  rm -rf -- "$conf" "$hooks"
  ((status == 0)) || die "pacstrap failed three times; the log is in $LOG. The disk is erased already: running the install again starts it over."
}

# ------------------------------------------------------------ reading ahead
#
# The packages are read off the stick into memory while the questions are
# asked, a minute or two in which the stick does nothing else, so that
# pacstrap finds them there: a USB stick reads at a fraction of an internal
# disk's speed, and pacman reads each package twice (its signature, then its
# files). Only what this computer installs, and only as much as leaves the
# live system a gigabyte of memory to spare: what does not fit, pacstrap
# reads as before. In the background, at the lowest priority, and stopped
# once pacstrap is done (prefetch_stop): nothing waits for it, and a failure
# costs nothing but the time it would have saved.

PREFETCH_PID=''

# The stick's files for the packages, and what they need, each signature
# before its package, one per line: as pacman finds them in the stick's
# repository alone, as stick_lacks does.
stick_files() { # package...
  local dir file
  dir=$(mktemp -d -t nova-stick.XXXXXX) || return 1
  mkdir "$dir/sync"
  cp -- "$OFFLINE_REPO/nova-offline.db" "$dir/sync/nova-offline.db"
  printf '[options]\nArchitecture = auto\nSigLevel = Never\n\n[nova-offline]\nServer = file://%s\n' "$OFFLINE_REPO" >"$dir/pacman.conf"
  while IFS= read -r file; do
    [[ $file != */* && -f $OFFLINE_REPO/$file ]] || continue
    printf '%s\n' "$OFFLINE_REPO/$file.sig" "$OFFLINE_REPO/$file"
  done < <(pacman --config "$dir/pacman.conf" --dbpath "$dir" --logfile /dev/null -Sp --print-format %f -- "$@" 2>/dev/null)
  rm -rf -- "$dir"
}

# Reads the files named on stdin into memory, up to a budget of bytes: each
# through a pipe, which no program skips reading, as one writing to
# /dev/null may. A file that is not there is passed over.
prefetch_read() { # budget
  local budget=$1 file size
  while IFS= read -r file; do
    size=$(stat -c %s -- "$file" 2>/dev/null) || continue
    ((budget >= size)) || return 0
    budget=$((budget - size))
    cat -- "$file" | cat >/dev/null
  done
}

# The memory the live system can give the packages, in bytes: what it has
# available, less a gigabyte for the install itself.
prefetch_budget() {
  local kib
  kib=$(awk '$1 == "MemAvailable:" { print $2 }' "$MEMINFO" 2>/dev/null)
  [[ $kib =~ ^[0-9]+$ ]] || kib=0
  kib=$((kib - 1024 * 1024))
  ((kib > 0)) || kib=0
  echo $((kib * 1024))
}

prefetch_packages() { # kernel [package...]
  offline_repo_ready || return 0
  [[ -z $PREFETCH_PID ]] || return 0
  local list budget packages=()
  list=$(package_set "$@" 2>/dev/null) || return 0
  budget=$(prefetch_budget)
  ((budget > 0)) || return 0
  mapfile -t packages <<<"$list"
  (
    trap - ERR EXIT
    set +e
    renice -n 19 -p "$BASHPID"
    ionice -c 3 -p "$BASHPID"
    stick_files "${packages[@]}" | prefetch_read "$budget"
  ) </dev/null >/dev/null 2>&1 &
  PREFETCH_PID=$!
}

# A process and every one it started, down to the last: each one stopped
# before its children are listed, so that it starts none after, and ended
# before them, so that none it waits for is started again in its place.
kill_tree() { # pid
  local child children
  kill -STOP "$1" 2>/dev/null || return 0
  children=$(pgrep -P "$1" 2>/dev/null) || children=''
  kill "$1" 2>/dev/null || true
  kill -CONT "$1" 2>/dev/null || true
  for child in $children; do kill_tree "$child"; done
}

# The reading ahead stopped, and what it started with it: the packages are
# in.
prefetch_stop() {
  [[ -n $PREFETCH_PID ]] || return 0
  kill_tree "$PREFETCH_PID"
  wait "$PREFETCH_PID" 2>/dev/null || true
  PREFETCH_PID=''
}

# pacstrap's output, line by line: into the log, onto the terminal (or, under
# the progress view, its parts and counts into the view), and the time of
# each of its parts into the log as steps of their own, from the lines pacman
# starts each with (it flushes its output after every one): the keyring and
# the package lists, fetching the packages (from the stick, or the internet),
# checking their signatures, unpacking them, and the hooks. Its output is
# not a terminal, so pacman draws no bars: it says "Packages (N)" once, then
# a line as each package downloads, as each is unpacked ("installing mesa..."),
# and as each hook runs ("( 5/36) Updating linux initcpios...").
pacstrap_feed() {
  local line part='Packages: keyring and lists' started next n=0 total=0 fetching=Downloading
  started=$(now_us)
  offline_repo_ready && ((!ONLINE_TOO)) && fetching="Reading from the stick"
  while IFS= read -r line; do
    printf '%s\n' "$line" >>"$LOG"
    ((PROGRESS)) || printf '%s\n' "$line" >&2
    next=''
    case $line in
      ':: Retrieving packages...'*) next='Packages: fetching' ;;
      'checking keyring...'*) next='Packages: checking signatures' ;;
      ':: Processing package changes...'*) next='Packages: unpacking' ;;
      ':: Running post-transaction hooks...'*) next='Packages: hooks' ;;
    esac
    if [[ -n $next && $next != "$part" ]]; then
      log_step "$part" "$started"
      part=$next started=$(now_us) n=0
      case $part in
        *fetching) progress_event part "$fetching" "$total" ;;
        *signatures) progress_event part "Checking signatures" ;;
        *unpacking) progress_event part Installing "$total" ;;
        *hooks) progress_event part "Running hooks" ;;
      esac
      continue
    fi
    ((PROGRESS)) || continue
    case $part:$line in
      *':Packages ('[0-9]*')'*)
        # pacman's own line, at its start, and digits alone: bash's
        # arithmetic below would run a $( ) in it, and read 08 as octal.
        if [[ $line =~ ^Packages\ \(([0-9]{1,6})\) ]]; then
          total=$((10#${BASH_REMATCH[1]}))
        fi
        ;;
      *fetching:*' downloading...')
        ((n < total)) && n=$((n + 1))
        line=${line% downloading...}
        progress_event count "$n" "$total" "${line# }"
        ;;
      *unpacking:'installing '*)
        n=$((n + 1))
        line=${line#installing }
        progress_event count "$n" "$total" "${line%...}"
        ;;
      *hooks:'('*'/'*') '*)
        if [[ $line =~ ^\(\ *([0-9]+)/([0-9]+)\)\ (.*)$ ]]; then
          progress_event count "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]%...}"
        fi
        ;;
    esac
  done
  log_step "$part" "$started"
}
