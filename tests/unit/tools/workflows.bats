#!/usr/bin/env bats

# The workflows run nothing a moved tag could change: the release's jobs hold
# Nova's signing key, and each action and container image they use is pinned
# to what it was when it was read (an action to a commit, an image to its
# digest, tools/pin-images). And git, as root in a container, runs on a
# checkout it was told is safe, and CI installs the tools of every test that
# fails there rather than skips; a test skips there only where it says why.

load ../test_helper

workflows() { printf '%s\n' "$REPO_ROOT"/.github/workflows/*.yml; }

@test "every container image is pinned by its digest" {
  local found
  found=$(grep -nE '^[[:space:]]*(container|image):[[:space:]]*[^[:space:]]' $(workflows) |
    grep -vE '(container|image):[[:space:]]*[a-z0-9./-]+:[A-Za-z0-9._-]+@sha256:[0-9a-f]{64}[[:space:]]*(#.*)?$' || true)
  [ -z "$found" ] || { echo "not pinned: $found"; false; }
  # And there are images to check: a workflow that names one another way
  # would pass unseen.
  grep -qE '(container|image):[[:space:]]*archlinux:base-devel@sha256:' $(workflows)
}

@test "every action is pinned to a commit, but the workflows of this repository" {
  local found
  found=$(grep -nE '^[[:space:]]*(-[[:space:]]*)?uses:' $(workflows) |
    grep -vE 'uses:[[:space:]]*([^@[:space:]]+@[0-9a-f]{40}([[:space:]]|$)|\./\.github/workflows/[A-Za-z0-9_.-]+\.ya?ml[[:space:]]*$)' || true)
  [ -z "$found" ] || { echo "not pinned: $found"; false; }
}

# A command that runs git: git and one of its commands, or a tool of Nova's
# whose own lines do.
GIT_COMMAND='(^|[[:space:];|&({]|\$\()git[[:space:]]+(-C|-c|config|describe|rev-parse|show|diff|log|tag|ls-files|ls-tree|status|cat-file|fetch|push|clone|commit|add|checkout|archive|merge-base|for-each-ref|init|worktree|grep|update-index|hash-object|rev-list|branch|remote|submodule)([[:space:]]|$)'

# The lines of a workflow's container jobs that run git as root before the
# job marks the checkout safe (git config --system --add safe.directory):
# "file:line: job: text". A line that runs it as the build user, to whom the
# job handed the checkout (sudo -u builder), is not one.
unsafe_git() { # tools-regex workflow...
  local tools=$1
  shift
  GIT_RE=$GIT_COMMAND TOOLS_RE=$tools awk '
    BEGIN { git = ENVIRON["GIT_RE"]; tools = ENVIRON["TOOLS_RE"] }
    FNR == 1 { injobs = 0; job = "" }
    /^jobs:/ { injobs = 1; next }
    injobs && /^  [A-Za-z0-9_-]+:[[:space:]]*$/ { job = $1; sub(/:$/, "", job); container[FILENAME, job] = 0; safe = 0; next }
    !injobs || job == "" { next }
    /^    container:/ { container[FILENAME, job] = 1 }
    {
      text = $0
      sub(/^[[:space:]]*#.*/, "", text); sub(/[[:space:]]#.*$/, "", text)
      if (text ~ /safe\.directory/) safe = 1
      else if (!safe && text !~ /sudo -u builder/ && (text ~ git || (tools != "" && text ~ tools)))
        found[++n] = FILENAME ":" FNR ": " job ":" text "\t" FILENAME SUBSEP job
    }
    END {
      for (i = 1; i <= n; i++) {
        split(found[i], part, "\t")
        if (container[part[2]]) print part[1]
      }
    }' "$@"
}

# The tools of Nova's that run git, as a regex of their paths.
git_tools() {
  local file list=()
  for file in "$REPO_ROOT"/tools/*; do
    grep -qE "$GIT_COMMAND" "$file" 2>/dev/null && list+=("tools/${file##*/}")
  done
  local IFS='|'
  echo "(${list[*]})([[:space:]\"';)]|\$)"
}

# A job in a container runs as root, on a checkout the runner's user owns,
# which git refuses ("dubious ownership"): actions/checkout's own
# safe.directory is gone after its step. kernel.yml's check of the kernel's
# version died of it.
@test "a container job that runs git as root marks the checkout safe first" {
  local tools found
  tools=$(git_tools)
  [[ $tools == *tools/kernel-version-check* ]]
  found=$(unsafe_git "$tools" $(workflows))
  [ -z "$found" ] || { echo "$found"; false; }
}

@test "the safe.directory check finds git, or a tool that runs it, before the checkout is marked safe" {
  setup_scratch
  cat >"$SCRATCH/w.yml" <<'YML'
jobs:
  plain:
    runs-on: ubuntu-latest
    steps:
      - run: git describe --tags
  late:
    runs-on: ubuntu-latest
    container: archlinux:base-devel@sha256:0
    steps:
      - name: Tools
        run: pacman -Syu --noconfirm --needed git # git describe needs it
      - run: tools/kernel-version-check unbuilt "$REF"
      - run: git config --system --add safe.directory "$GITHUB_WORKSPACE"
      - run: git describe --tags
  builder:
    runs-on: ubuntu-latest
    container: archlinux:base-devel@sha256:0
    steps:
      - run: sudo -u builder -H git describe --tags
YML
  run unsafe_git '(tools/kernel-version-check)([[:space:]"'"'"';)]|$)' "$SCRATCH/w.yml"
  teardown_scratch
  [ "$status" -eq 0 ]
  [ "$output" = "$SCRATCH/w.yml:12: late:      - run: tools/kernel-version-check unbuilt \"\$REF\"" ]
}

# The tests that fail under CI's NOVA_STRICT_TESTS where what they need is
# missing, rather than skip (test_helper.bash's needs), and the packages
# that bring it. CI's check job installs each one, or its image has it
# already. env-d.bats ran uwsm's own prepare-env.sh only where uwsm was, and
# CI had none: the test skipped there and passed what was never run. A file
# that calls needs, or reads NOVA_STRICT_TESTS (as tests/qml/run does, for
# the shell's QML tests), needs a line here, and its packages in CI's Tools
# step; a word with a dot is a locale the Tools step makes, and one in
# brackets a repository it turns on in pacman.conf.
STRICT_TESTS=(
  "tests/qml/run|sway quickshell dbus python" # sway for the bar's panels; quickshell, built with Nova's patches (packaging/quickshell); dbus and python for a test's own bus and its stub app (tests/qml/stubs/dbus-app)
  "tests/unit/battery/info.bats|rust"
  "tests/unit/browser/adblock.bats|glibc en_US.UTF-8"
  "tests/unit/cli/font-set.bats|libxml2" # xmllint
  "tests/unit/cli/launch-shell.bats|quickshell"
  "tests/unit/cli/monitor.bats|lua"
  "tests/unit/cli/patch-ram.bats|glibc en_US.UTF-8"
  "tests/unit/cli/update-apply.bats|pacman [multilib]"
  "tests/unit/cli/x11-scale.bats|socat"
  "tests/unit/hardware/hid-config.bats|systemd" # udevadm
  "tests/unit/hardware/hw.bats|shellcheck"
  "tests/unit/hardware/packages.bats|pacman"
  "tests/unit/hardware/profiles.bats|glibc en_US.UTF-8 acl" # setfacl
  "tests/unit/hardware/udev.bats|systemd"
  "tests/unit/installer/install.bats|pacman libarchive"
  "tests/unit/packaging/linux-nova-release.bats|rsync"
  "tests/unit/preview/front.bats|dbus rust" # dbus-run-session, and cargo
  "tests/unit/session/env-d.bats|uwsm"
  "tests/unit/session/keyring-migrate.bats|rust"
  "tests/unit/session/memory-reserve.bats|systemd" # systemd-analyze
  "tests/unit/session/mime.bats|glib2 gtk3 shared-mime-info" # gtk3 brings desktop-file-utils
  "tests/unit/session/pam.bats|polkit sudo"
  "tests/unit/session/password-change.bats|rust"
  "tests/unit/session/reboot-watchdog.bats|systemd"
  "tests/unit/session/responsive.bats|systemd"
  "tests/unit/session/session-guard.bats|systemd"
  "tests/unit/session/session-profile.bats|bash" # useradd's login shell, builder's
  "tests/unit/session/system-account.bats|systemd"
  "tests/unit/session/unit-order.bats|systemd"
  "tests/unit/session/xdg-utils.bats|xdg-utils"
  "tests/unit/shell/alloc.bats|rust quickshell" # quickshell links jemalloc
  "tests/unit/shell/indicator-status.bats|rust"
  "tests/unit/sleep/report.bats|rust"
  "tests/unit/theme/cursor.bats|librsvg xorg-xcursorgen hyprcursor libarchive"
  "tests/unit/tools/apps-recipes-check.bats|pacman libarchive"
  "tests/unit/tools/build-site.bats|cmark-gfm"
  "tests/unit/tools/features-gone.bats|git"
)
# What archlinux:base-devel has before the Tools step: base's systemd, bash,
# glibc and pacman, and pacman's libarchive (bsdtar).
IMAGE_PACKAGES='systemd bash glibc pacman libarchive'

# The packages ci.yml's Tools step installs, a line each.
ci_packages() {
  awk '/pacman -Syu/ { on = 1 } on { print; if (!/\\$/) exit }' "$REPO_ROOT/.github/workflows/ci.yml" |
    tr -s ' \\' '\n\n' | grep -vxE '(pacman|-Syu|--[a-z]+)?'
}

# The locales the Tools step makes with locale-gen, a line each.
ci_locales() {
  grep -qx ' *locale-gen' "$REPO_ROOT/.github/workflows/ci.yml" &&
    sed -n "s|^ *echo '\([^ ]*\) UTF-8' >/etc/locale.gen\$|\1|p" "$REPO_ROOT/.github/workflows/ci.yml"
}

# The repositories the Tools step adds to pacman.conf, before its pacman
# -Syu, a line each, in brackets.
ci_repos() {
  awk '/pacman -Syu/ { exit } { print }' "$REPO_ROOT/.github/workflows/ci.yml" |
    sed -n 's|^ *printf .\\n\(\[[a-z0-9-]*\]\)\\nInclude = [^ ]*\\n. >>/etc/pacman\.conf$|\1|p'
}

# Each skip and needs in the tests, read as bash reads them
# (silent-checks.awk): "<file>:<line>: skip" or "<file>:<line>: needs".
skips_and_needs() {
  (cd "$REPO_ROOT" && find tests \( -name '*.bats' -o -name '*.bash' \) -print0 | LC_ALL=C sort -z |
    xargs -0 awk -v list=skips -f tests/unit/tools/silent-checks.awk)
}

# The files under tests whose skips go through needs, or that read
# NOVA_STRICT_TESTS themselves (its value, not a word about it or a setting
# of it), a line each: a test, or the QML tests' runner. test_helper.bash's
# own reading is needs.
strict_files() {
  {
    skips_and_needs | sed -n 's/:[0-9]*: needs$//p'
    (cd "$REPO_ROOT" && grep -rlE '\$\{?NOVA_STRICT_TESTS' tests | grep -vx tests/unit/test_helper.bash)
  } | LC_ALL=C sort -u
}

@test "CI installs the tools of every test that fails there rather than skips" {
  local line file package installed strict listed=' ' bad=() packages
  installed=" $(ci_packages | tr '\n' ' ') $(ci_locales | tr '\n' ' ') $(ci_repos | tr '\n' ' ') $IMAGE_PACKAGES "
  strict=" $(strict_files | tr '\n' ' ') "
  # The list read is the right one, and CI runs the tests strictly.
  [[ $installed == *" bats "* && $installed == *" shellcheck "* && $installed == *" en_US.UTF-8 "* && $installed == *" [multilib] "* ]]
  grep -q 'env NOVA_STRICT_TESTS=1 make test' "$REPO_ROOT/.github/workflows/ci.yml"
  grep -q 'env NOVA_STRICT_TESTS=1 tests/qml/run' "$REPO_ROOT/.github/workflows/ci.yml"
  # And the Rust tests, whose needs (nova_sd::testing) panics under it.
  grep -qx ' *sudo -u builder -H env NOVA_STRICT_TESTS=1 cargo test --locked --workspace' "$REPO_ROOT/.github/workflows/ci.yml"
  fails grep -qE 'cargo test( |$)' <(grep -v 'NOVA_STRICT_TESTS=1 cargo test' "$REPO_ROOT/.github/workflows/ci.yml" | grep -v '^ *#')
  for line in "${STRICT_TESTS[@]}"; do
    file=${line%%|*}
    listed+="$file "
    [[ $strict == *" $file "* ]] || bad+=("$file skips in CI too: it calls no needs, and does not read NOVA_STRICT_TESTS")
    read -ra packages <<<"${line#*|}"
    for package in "${packages[@]}"; do
      [[ $installed == *" $package "* ]] || bad+=("$file needs $package, which CI does not install")
    done
  done
  for file in $strict; do
    [[ $listed == *" $file "* ]] || bad+=("$file calls needs or reads NOVA_STRICT_TESTS, and is not listed here with the packages CI installs for it")
  done
  ((${#bad[@]} == 0)) || { printf '%s\n' "${bad[@]}" >&2; return 1; }
}

# The skips CI is allowed, each with why: what no runner of CI's has, or
# what CI has and a user namespace (nova-verify's seal) cannot. Every
# other skip in the tests is a needs (test_helper.bash), which fails under
# CI's NOVA_STRICT_TESTS, so that a package CI stops installing fails the
# test rather than passes it unseen: until 2026-12-05 a dozen bare skips
# (socat, udevadm, pacman, polkit, visudo, Quickshell, dbus-run-session and
# more) would each have passed so, and env-d.bats' did.
# "<file>|<the skip's words, as written>|<why CI may skip it>".
ALLOWED_SKIPS=(
  "tests/unit/test_helper.bash|needs \$1|needs' own, which under NOVA_STRICT_TESTS fails first"
  "tests/unit/cli/browser-handoff.bats|no /usr/bin/google-chrome-stable here|Google Chrome is not in Arch's repositories, only in the AUR"
  "tests/unit/cli/browser-handoff.bats|/etc/chrome-flags.conf here has flags of its own|a computer's own Chrome flags, which a test may not move; CI has no Chrome"
  "tests/unit/cli/doctor.bats|no user namespaces here to run it as root|CI's container makes no user namespace"
  "tests/unit/cli/update-apply.bats|no user namespaces here to run it as root|CI's container makes no user namespace"
  "tests/unit/hardware/profiles.bats|no user namespaces here to mount a small disk in|CI's container makes no user namespace"
  "tests/unit/hardware/profiles.bats|no group here besides its own to give a file|a user namespace (nova-verify's seal) maps one group alone; CI's builder is in users, which the test below checks"
  "tests/unit/installer/boot-check.bats|no user namespaces here to run it as root|CI's container makes no user namespace"
  "tests/unit/network/status.bats|no wireless interface on this computer|CI's runner has no Wi-Fi card"
  "tests/unit/session/system-account.bats|no user namespaces here to be a system account in|CI's container makes no user namespace"
  "tests/unit/tools/test-helper.bats|no user namespaces here|CI's container makes no user namespace"
)

@test "a test skips in CI only where ALLOWED_SKIPS says why; every other skip is a needs" {
  local entry file line words src allowed=$'\n' seen=$'\n' bad=()
  for entry in "${ALLOWED_SKIPS[@]}"; do
    [[ $entry == *'|'?*'|'?* ]] || bad+=("$entry: an entry of ALLOWED_SKIPS names a file, the skip's words and why")
    allowed+="${entry%|*}"$'\n'
  done
  # A list that found nothing would leave each entry unseen, and fail.
  while IFS=: read -r file line _; do
    src=$(sed -n "${line}p" "$REPO_ROOT/$file")
    words=''
    if [[ $src =~ (^|[^[:alnum:]_])skip[[:space:]]+\"([^\"]*)\" || $src =~ (^|[^[:alnum:]_])skip[[:space:]]+\'([^\']*)\' ]]; then
      words=${BASH_REMATCH[2]}
    fi
    [[ -n $words ]] || { bad+=("$file:$line: a skip says why, in quotes on its line: $src"); continue; }
    seen+="$file|$words"$'\n'
    [[ $allowed == *$'\n'"$file|$words"$'\n'* ]] ||
      bad+=("$file:$line: skips in CI too, and passes what never ran: needs (test_helper.bash) fails there instead; or list it in ALLOWED_SKIPS with why CI may skip it")
  done < <(skips_and_needs | sed -n 's/: skip$//p')
  for entry in "${ALLOWED_SKIPS[@]}"; do
    [[ $seen == *$'\n'"${entry%|*}"$'\n'* ]] || bad+=("${entry%|*}: in ALLOWED_SKIPS, and no test skips so")
  done
  ((${#bad[@]} == 0)) || { printf '%s\n' "${bad[@]}" >&2; return 1; }
}

# profiles.bats gives a file another group of the runner's, and skips where
# there is none (a user namespace maps one alone): CI's builder has a second
# one, so the test runs there.
@test "CI's build user is in a group besides its own" {
  grep -qx ' *useradd -m -G users builder' "$REPO_ROOT/.github/workflows/ci.yml"
}
