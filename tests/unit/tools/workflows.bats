#!/usr/bin/env bats

# The workflows run nothing a moved tag could change: the release's jobs hold
# Nova's signing key, and each action and container image they use is pinned
# to what it was when it was read (an action to a commit, an image to its
# digest, tools/pin-images), and no step's script has a value pasted into
# it that could run as code. Every script runs under bash -eo pipefail. And
# git, as root in a container, runs on a checkout it was told is safe, and
# CI installs the tools of every test that fails there rather than skips; a
# test skips there only where it says why.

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

# GitHub runs a step's script with bash -e alone unless its workflow, job
# or step says shell: bash, which adds pipefail: without it a pipeline whose
# first command fails goes on with what that printed, and promote's curl |
# tar read a nova.db cut short as a shorter list of packages (review177).
# The tests run each script under -eo pipefail, as these say GitHub does.
@test "every workflow's scripts run under bash -eo pipefail: its defaults say shell: bash, and nothing says another" {
  local file bad=() seen=0
  for file in $(workflows); do
    grep -qE '^[[:space:]]*(- )?run:' "$file" || continue
    seen=$((seen + 1))
    awk 'before == "defaults:" && last == "  run:" && $0 == "    shell: bash" { found = 1 }
      { before = last; last = $0 } END { exit !found }' "$file" ||
      bad+=("${file##*/}: no defaults: run: shell: bash")
    while IFS= read -r line; do bad+=("${file##*/}:$line"); done < <(grep -nE '^[[:space:]]*shell:' "$file" |
      grep -vE '^[0-9]+:[[:space:]]*shell:[[:space:]]*bash[[:space:]]*(#.*)?$')
  done
  [ "$seen" -ge 10 ]
  ((${#bad[@]} == 0)) || { printf '%s\n' "${bad[@]}"; false; }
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
# job handed the checkout (sudo -u builder), is not one; nor is a tool named
# in an expression, ${{ … }} (a cache's key, hashFiles), which runs nothing,
# though the rest of its line counts.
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
      shown = text
      while ((i = index(text, "${{")) > 0) {
        rest = substr(text, i + 3)
        j = index(rest, "}}")
        text = substr(text, 1, i - 1) (j ? " " substr(rest, j + 2) : "")
      }
      if (text ~ /safe\.directory/) safe = 1
      else if (!safe && text !~ /sudo -u builder/ && (text ~ git || (tools != "" && text ~ tools)))
        found[++n] = FILENAME ":" FNR ": " job ":" shown "\t" FILENAME SUBSEP job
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
      - uses: actions/cache@0
        with:
          key: kernel-${{ hashFiles('tools/kernel-version-check') }}
      - name: Tools
        run: pacman -Syu --noconfirm --needed git # git describe needs it
      - run: tools/kernel-version-check unbuilt "$REF"
      - run: echo ${{ hashFiles('x') }} && tools/kernel-version-check unbuilt "$REF"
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
  [ "$output" = "$SCRATCH/w.yml:15: late:      - run: tools/kernel-version-check unbuilt \"\$REF\"
$SCRATCH/w.yml:16: late:      - run: echo \${{ hashFiles('x') }} && tools/kernel-version-check unbuilt \"\$REF\"" ]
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
# join-enterprise.bats needs no package: what it needs is the TMPDIR CI
# gives the tests, a folder not below /tmp, which has the sticky bit.
STRICT_TESTS=(
  "tests/qml/run|sway quickshell dbus python" # sway for the bar's panels; quickshell, built with Nova's patches (packaging/quickshell); dbus and python for a test's own bus and its stub app (tests/qml/stubs/dbus-app)
  "tests/unit/apps/build.bats|systemd" # systemd-tmpfiles
  "tests/unit/battery/info.bats|rust"
  "tests/unit/browser/adblock.bats|glibc en_US.UTF-8"
  "tests/unit/cli/doctor-units.bats|systemd"
  "tests/unit/cli/font-set.bats|libxml2" # xmllint
  "tests/unit/cli/launch-browser.bats|rust" # cargo builds nova-launch, whose --words it runs
  "tests/unit/cli/launch-shell.bats|quickshell"
  "tests/unit/cli/monitor.bats|lua"
  "tests/unit/cli/patch-ram.bats|glibc en_US.UTF-8"
  "tests/unit/cli/shell-ipc.bats|rust quickshell socat" # cargo builds nova-shell, which is compared with qs ipc against a real Quickshell; socat binds a Wayland socket
  "tests/unit/cli/update-apply.bats|pacman [multilib]"
  "tests/unit/cli/x11-scale.bats|socat"
  "tests/unit/hardware/dgpu-display.bats|systemd" # udevadm
  "tests/unit/hardware/hid-config.bats|systemd" # udevadm
  "tests/unit/hardware/hw.bats|shellcheck systemd" # systemd-analyze
  "tests/unit/hardware/packages.bats|pacman"
  "tests/unit/hardware/power-path.bats|systemd"
  "tests/unit/hardware/profiles.bats|glibc en_US.UTF-8 acl" # setfacl
  "tests/unit/hardware/udev.bats|systemd"
  "tests/unit/installer/install.bats|pacman libarchive"
  "tests/unit/installer/usb.bats|systemd" # systemd-tmpfiles
  "tests/unit/packaging/hyprland-policy-tests.bats|gtest hyprutils" # the PKGBUILD's check() builds the policy's cases against them
  "tests/unit/packaging/hyprland-short-slice.bats|" # no package: a kernel of 6.12 or later that names a task's slice, which the runner has
  "tests/unit/packaging/linux-nova-release.bats|rsync"
  "tests/unit/preview/front.bats|dbus rust" # dbus-run-session, and cargo
  "tests/unit/session/batch-move.bats|systemd rust" # a user manager of its own, and cargo for nova-sessiond's test
  "tests/unit/session/env-d.bats|uwsm"
  "tests/unit/session/font-cache.bats|fontconfig noto-fonts" # fc-cache and fc-list, and two fonts of two families
  "tests/unit/session/keyring-migrate.bats|rust"
  "tests/unit/session/memory-reserve.bats|systemd" # systemd-analyze
  "tests/unit/session/mime.bats|glib2 gtk3 shared-mime-info" # gtk3 brings desktop-file-utils
  "tests/unit/session/pam.bats|polkit sudo"
  "tests/unit/session/password-change.bats|rust"
  "tests/unit/session/reboot-watchdog.bats|systemd"
  "tests/unit/session/responsive.bats|systemd"
  "tests/unit/session/session-guard.bats|systemd"
  "tests/unit/session/session-profile.bats|bash" # useradd's login shell, builder's
  "tests/unit/session/shader-cache.bats|flatpak" # flatpak's own override file
  "tests/unit/session/system-account.bats|systemd"
  "tests/unit/session/tpm2-measure.bats|systemd"
  "tests/unit/session/unit-order.bats|systemd"
  "tests/unit/session/xdg-utils.bats|xdg-utils"
  "tests/unit/shell/alloc.bats|rust quickshell sway mesa" # quickshell links jemalloc; sway, and mesa's llvmpipe, draw the shell's shaders
  "tests/unit/shell/app-library.bats|rust" # cargo builds nova-app-library
  "tests/unit/shell/clipboard-text.bats|rust" # cargo builds nova-clipboard-capture
  "tests/unit/shell/indicator-status.bats|rust"
  "tests/unit/shell/join-enterprise.bats|" # no package: a TMPDIR not below /tmp
  "tests/unit/shell/keys.bats|rust" # cargo builds nova-shell, which runs the old commands of the shell's keys
  "tests/unit/shell/picture-copy.bats|libvips libheif" # an AVIF's thumbnail, drawn by vips through libheif
  "tests/unit/sleep/fake-computer.bash|rust" # cargo builds nova-sleep, which hook.bats runs through it
  "tests/unit/sleep/report.bats|rust"
  "tests/unit/theme/cursor.bats|librsvg xorg-xcursorgen hyprcursor libarchive"
  "tests/unit/theme/wallpapers-render.bats|libvips"
  "tests/unit/theme/wallpapers-version.bats|pacman" # vercmp
  "tests/unit/tools/apps-recipes-check.bats|pacman libarchive"
  "tests/unit/tools/build-site.bats|cmark-gfm"
  "tests/unit/tools/features-gone.bats|git"
  "tests/unit/tools/tree-strays.bats|git"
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
# (silent-checks.awk), and where it is: "<file>:<line>: <skip|needs>
# <where>", where @test, a function's <name>(), or - outside both.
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
    skips_and_needs | sed -n 's/:[0-9]*: needs [^ ]*$//p'
    (cd "$REPO_ROOT" && grep -rlE '\$\{?NOVA_STRICT_TESTS' tests | grep -vx tests/unit/test_helper.bash)
  } | LC_ALL=C sort -u
}

@test "CI installs the tools of every test that fails there rather than skips" {
  local line file package installed strict listed=' ' bad=() packages target
  installed=" $(ci_packages | tr '\n' ' ') $(ci_locales | tr '\n' ' ') $(ci_repos | tr '\n' ' ') $IMAGE_PACKAGES "
  strict=" $(strict_files | tr '\n' ' ') "
  # The list read is the right one, and CI runs the tests strictly, in a
  # TMPDIR of their own, as short as /tmp (ci.yml says why), which the
  # Tools step makes: the Unit tests step is one line, as tools read it.
  # And every QML test runs strictly but svg-files where a candidate asked
  # for Arch's qt6-svg (tests/unit/tools/qt6-svg-check.bats).
  [[ $installed == *" bats "* && $installed == *" shellcheck "* && $installed == *" en_US.UTF-8 "* && $installed == *" [multilib] "* ]]
  # With the CARGO_TARGET_DIR the package's check() exports, so that a test
  # that would fail in the release build fails here first.
  target=$(sed -n '/^check() {/,/^}/s/^ *export CARGO_TARGET_DIR=\(.*\)$/\1/p' "$REPO_ROOT/packaging/nova/PKGBUILD")
  [ -n "$target" ]
  grep -q "^ *run: sudo -u builder -H env NOVA_STRICT_TESTS=1 TMPDIR=/t CARGO_TARGET_DIR=$target make test" "$REPO_ROOT/.github/workflows/ci.yml"
  grep -qx ' *install -d -m 700 -o builder /t' "$REPO_ROOT/.github/workflows/ci.yml"
  grep -qE '^ *sudo -u builder -H env NOVA_STRICT_TESTS=1 ([A-Z_]+="?[^ ]*"? )*tests/qml/run --root /tmp/nova-root "\$\{names\[@\]\}"$' "$REPO_ROOT/.github/workflows/ci.yml"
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

# The check job's parts, its matrix's entries: "<part>" or "<part> <k>/<n>"
# a line each, as ci.yml lists them; "bad: <entry>" for one of another
# form, which the checks below would not read.
ci_parts() {
  awk '/^  check:$/ { on = 1; next } on && /^  [^ ]/ { exit }
    on && /^        include:$/ { inside = 1; next }
    inside && /^          - / {
      entry = $0; sub(/^          - /, "", entry)
      if (entry ~ /^part: [a-z]+$/) { sub(/^part: /, "", entry); print entry }
      else if (entry ~ /^\{ part: [a-z]+, shard: [0-9]+\/[0-9]+ \}$/) { gsub(/[{},]|part: |shard: /, "", entry); sub(/^ +/, "", entry); sub(/ +$/, "", entry); gsub(/ +/, " ", entry); print entry }
      else print "bad: " entry
      next
    }
    inside { inside = 0 }' "$REPO_ROOT/.github/workflows/ci.yml"
}

# The unit tests and the QML tests run in parts side by side, one job of
# the check job's matrix each; tools/test-shards splits them, each file
# into one part of any number (tests/unit/tools/test-shards.bats). Here:
# the matrix has every part of 1..n of each kind, and one n; each step that
# says which parts run it names a part there is, each part runs a step of
# its own, and each step after the setup says its parts; the parts run
# their share, keep what they ran, and the tests job fails unless every
# file ran in one part and every part passed.
@test "CI runs every part of the unit and QML tests, and fails unless each file ran in one and every part passed" {
  local ci=$REPO_ROOT/.github/workflows/ci.yml parts kind n k named part step bad=() job
  parts=$(ci_parts)
  [[ $parts != *bad:* ]] || { echo "$parts"; false; }
  grep -qx checks <<<"$parts"
  grep -qx shell <<<"$parts"
  for kind in unit qml; do
    n=$(sed -n "s|^$kind [0-9]*/||p" <<<"$parts" | sort -u)
    [[ $n =~ ^[1-9][0-9]*$ ]] || bad+=("$kind's parts are not of one n: $(grep "^$kind " <<<"$parts" | tr '\n' ' ')")
    [[ $n =~ ^[1-9][0-9]*$ ]] || continue
    [ "$(grep "^$kind " <<<"$parts")" = "$(for ((k = 1; k <= n; k++)); do echo "$kind $k/$n"; done)" ] ||
      bad+=("$kind's parts are not 1/$n to $n/$n, each once: $(grep "^$kind " <<<"$parts" | tr '\n' ' ')")
  done
  # A step for a part there is not would run nowhere.
  named=$(grep -oE "matrix\.part == '[^']*'" "$ci" | sed -E "s/.*'(.*)'/\1/" | sort -u)
  [ -n "$named" ]
  for part in $named; do
    grep -qx "$part" < <(cut -d' ' -f1 <<<"$parts") || bad+=("a step's if: names the part $part, which the matrix has not")
  done
  for part in $(cut -d' ' -f1 <<<"$parts" | sort -u); do
    grep -qx "$part" <<<"$named" || bad+=("the part $part runs no step of its own")
  done
  # The setup is the steps before Shell lint, which every part runs; each
  # step from there says its parts: one that did not would run in every
  # part, and one that keeps an artifact by a name of its own would fail in
  # all but the first.
  while IFS= read -r step; do bad+=("a step of the check job after its setup says no part in its if: $step"); done < <(
    awk '/^  check:$/ { on = 1; next } on && /^  [^ ]/ { exit } !on { next }
      /^      - / { if (name != "" && !part) print name; name = $0; part = 0 }
      /^      - name: Shell lint$/ { after = 1 }
      !after { name = ""; next }
      /^        if: .*matrix\.part == / { part = 1 }
      END { if (name != "" && !part) print name }' "$ci")
  ((${#bad[@]} == 0)) || { printf '%s\n' "${bad[@]}"; false; }
  # Each part's share, and what it ran kept for the tests job, when a test
  # failed too.
  workflow_step ci.yml check 'Unit tests' | grep -qx "        if: matrix.part == 'unit'"
  workflow_step ci.yml check 'Unit tests' | grep -qxF '        run: sudo -u builder -H env NOVA_STRICT_TESTS=1 TMPDIR=/t CARGO_TARGET_DIR=target make test TEST_SHARD=${{ matrix.shard }} TEST_LOG=out/tests BATS_REPORT=out/tests/unit-${{ matrix.shard }}'
  workflow_step ci.yml check "Shell logic and the bar's panels" | grep -qx "        if: matrix.part == 'qml'"
  workflow_step ci.yml check "Shell logic and the bar's panels" | grep -qxF '          SHARD: ${{ matrix.shard }}'
  workflow_step ci.yml check "Shell logic and the bar's panels" | grep -qxF '          files=$(tools/test-shards "$SHARD" tests/qml/*-test.qml | LC_ALL=C sort)'
  workflow_step ci.yml check 'Keep the list of what this part ran' | grep -qxF "        if: always() && (matrix.part == 'unit' || matrix.part == 'qml')"
  workflow_step ci.yml check 'Keep the list of what this part ran' | grep -qxF '          path: out/tests'
  workflow_step ci.yml check 'Keep the list of what this part ran' | grep -qxF '          name: tests-${{ strategy.job-index }}'
  # The tests job: after every part, also one that failed, the lists of
  # all of them, and the run's one result.
  job=$(awk '/^  [a-z-]+:$/ { name = $1 } name == "tests:"' "$ci")
  grep -qxF '    needs: check' <<<"$job"
  grep -qxF '    if: ${{ !cancelled() }}' <<<"$job"
  grep -qxF '          pattern: tests-*' <<<"$job"
  grep -qxF '          path: out/tests' <<<"$job"
  grep -qxF '          merge-multiple: true' <<<"$job"
  grep -qxF '        run: tools/test-shards check out/tests' <<<"$job"
  grep -qxF '          CHECK: ${{ needs.check.result }}' <<<"$job"
  grep -qxF '          [[ $CHECK == success ]] ||' <<<"$job"
  # Every part says how it went: none is cancelled for another's failure.
  awk '/^  check:$/ { on = 1; next } on && /^  [^ ]/ { exit } on' "$ci" | grep -qxF '      fail-fast: false'
}

# The skips CI is allowed (tests/unit/allowed-skips.txt), a line each:
# "<file>|<tests>|<the skip's line>|<why>".
allowed_skips() { grep -vE '^(#|$)' "$REPO_ROOT/tests/unit/allowed-skips.txt"; }

# An entry of allowed-skips.txt: its file, its count of tests (- for needs'
# own) and the skip's line, in BASH_REMATCH[1], [2] and [3].
ALLOWED_ENTRY='^([^|]+)\|([1-9][0-9]*|-)\|(.+)\|[^|]+$'

# needs' own line, the one entry that counts no tests: under
# NOVA_STRICT_TESTS it never skips.
NEEDS_OWN='tests/unit/test_helper.bash|-|skip "needs $1"'

# What is wrong with the skips under $REPO_ROOT/tests, a line each: an entry
# of allowed-skips.txt that is not one, or whose line starts with its skip
# (and so would allow it under any guard); a skip not in that list, one
# whose words are not in quotes on its line, and an allowed one outside a
# test, setup or setup_file; and an entry no test uses, or whose count is
# not the number of tests that may skip so (one for each test the line is
# in, each test of the file for one in setup or setup_file). A skip's line
# is matched whole, so that the words of an allowed one given to another
# skip in the same file are found: until 2026-12-05 the file and the words
# were all that was matched. The count finds a test given a copy of an
# allowed line, which would never run in CI either.
unallowed_skips() {
  local entry file count line src where n key
  local -A allowed=() counted=() seen=()
  while IFS= read -r entry; do
    if [[ ! $entry =~ $ALLOWED_ENTRY ]]; then
      echo "$entry: a line of allowed-skips.txt names a file, how many of its tests may skip so, the skip's line and why"
      continue
    fi
    file=${BASH_REMATCH[1]} count=${BASH_REMATCH[2]} line=${BASH_REMATCH[3]}
    if [[ "$file|$count|$line" != "$NEEDS_OWN" ]]; then
      [[ $count != - ]] || echo "$entry: only needs' own line counts no tests"
      [[ ! $line =~ ^((then|else|do|\{)[[:space:]]+)?skip([[:space:]]|$) ]] ||
        echo "$entry: an allowed skip has its guard on its line: one that starts with the skip would allow it under any guard in the file"
    fi
    allowed["$file|$line"]=$count
    counted["$file|$line"]=0
  done < <(allowed_skips)
  while IFS=: read -r file line where; do
    where=${where##* }
    src=$(sed -n "${line}p" "$REPO_ROOT/$file")
    src=${src#"${src%%[![:space:]]*}"}
    # Its words in quotes on its line, which tools/skips-check finds in
    # bats' report of CI's run.
    if [[ ! $src =~ (^|[^[:alnum:]_])skip[[:space:]]+(\"[^\"]+\"|\'[^\']+\') ]]; then
      echo "$file:$line: a skip says why, in quotes on its line: $src"
      continue
    fi
    key="$file|$src"
    seen[$key]=1
    if [[ -z ${allowed[$key]+set} ]]; then
      echo "$file:$line: skips in CI too, and passes what never ran: needs (test_helper.bash) fails there instead; or list its line in tests/unit/allowed-skips.txt with why CI may skip it: $src"
      continue
    fi
    [[ ${allowed[$key]} != - ]] || continue
    case $where in
      @test) n=1 ;;
      'setup()' | 'setup_file()') n=$(grep -cE '^@test .*\{[[:space:]]*(#.*)?$' "$REPO_ROOT/$file") ;;
      *)
        echo "$file:$line: an allowed skip is in a test, or in setup or setup_file, where the tests it skips can be counted; not in $where: $src"
        continue
        ;;
    esac
    counted[$key]=$((${counted[$key]} + n))
  done < <(skips_and_needs | grep ': skip [^ ]*$')
  while IFS= read -r entry; do
    [[ $entry =~ $ALLOWED_ENTRY ]] || continue
    count=${BASH_REMATCH[2]} key="${BASH_REMATCH[1]}|${BASH_REMATCH[3]}"
    if [[ -z ${seen[$key]+set} ]]; then
      echo "$key: in allowed-skips.txt, and no test skips so"
    elif [[ $count != - && ${counted[$key]} != "$count" ]]; then
      echo "$key: allowed-skips.txt lets $count of the file's tests skip so, and ${counted[$key]} can"
    fi
  done < <(allowed_skips)
}

@test "a test skips in CI only where allowed-skips.txt says why; every other skip is a needs" {
  local found
  # A list that found nothing would leave each entry unseen, and fail.
  [ "$(allowed_skips | wc -l)" -gt 5 ]
  found=$(unallowed_skips)
  [ -z "$found" ] || { echo "$found" >&2; false; }
}

@test "the allowed-skips check matches a skip's whole line: its words under another guard are not allowed" {
  setup_scratch
  mkdir -p "$SCRATCH/tests/unit/tools"
  cp "$REPO_ROOT/tests/unit/tools/silent-checks.awk" "$SCRATCH/tests/unit/tools/"
  # TEST for @test, which bats would read as one of this file's own.
  sed 's/^TEST /@test /' >"$SCRATCH/tests/unit/a.bats" <<'BATS'
#!/usr/bin/env bats
TEST "x" {
  unshare -r true 2>/dev/null || skip "no user namespaces here"
  [[ -n $other ]] || skip "no user namespaces here"
  skip no-quotes
}
BATS
  printf '%s\n' '# a comment' \
    'tests/unit/a.bats|1|unshare -r true 2>/dev/null || skip "no user namespaces here"|CI makes none' \
    'tests/unit/a.bats|1|[[ -n $gone ]] || skip "gone"|no test has it' >"$SCRATCH/tests/unit/allowed-skips.txt"
  REPO_ROOT=$SCRATCH run unallowed_skips
  teardown_scratch
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "tests/unit/a.bats:4: skips in CI too, and passes what never ran: needs (test_helper.bash) fails there instead; or list its line in tests/unit/allowed-skips.txt with why CI may skip it: [[ -n \$other ]] || skip \"no user namespaces here\"" ]
  [ "${lines[1]}" = "tests/unit/a.bats:5: a skip says why, in quotes on its line: skip no-quotes" ]
  [ "${lines[2]}" = "tests/unit/a.bats|[[ -n \$gone ]] || skip \"gone\": in allowed-skips.txt, and no test skips so" ]
  [ "${#lines[@]}" -eq 3 ]
}

# What the docs tell a person to run by hand: a gh workflow run names a
# workflow that runs so (workflow_dispatch), and each -f a field of it. An
# input renamed or dropped (promote's arch_qt6_svg, which it now reads from
# the candidate) fails here, not in a release that cannot wait.
@test "every gh workflow run in the docs names a workflow run by hand, and fields it takes" {
  local seen=0 file wf fields field inputs bad=()
  while IFS=: read -r file wf fields; do
    seen=$((seen + 1))
    [[ -f $REPO_ROOT/.github/workflows/$wf ]] || { bad+=("$file: $wf is no workflow"); continue; }
    grep -q '^  workflow_dispatch:' "$REPO_ROOT/.github/workflows/$wf" || { bad+=("$file: $wf runs not by hand"); continue; }
    # Its inputs: the keys six spaces in, under workflow_dispatch.
    inputs=$(awk '/^  workflow_dispatch:/ { on = 1; next } on && /^([^ ]|  ?[^ ])/ { on = 0 }
      on && /^      [A-Za-z_][A-Za-z0-9_-]*:/ { sub(/^ */, ""); sub(/:.*/, ""); print }' "$REPO_ROOT/.github/workflows/$wf")
    for field in $fields; do
      grep -qx -- "$field" <<<"$inputs" || bad+=("$file: $wf takes no $field")
    done
  done < <(cd "$REPO_ROOT" && grep -oE 'gh workflow run [A-Za-z0-9_.-]+[^`]*' docs/*.md docs/*/*.md README.md |
    sed -E 's/^([^:]*):gh workflow run ([^ ]+)(.*)$/\1:\2:\3/' |
    awk -F: '{ n = split($3, w, " "); f = ""; for (i = 1; i < n; i++) if (w[i] == "-f" || w[i] == "-F" || w[i] == "--field" || w[i] == "--raw-field") { v = w[i + 1]; sub(/=.*/, "", v); f = f " " v } print $1 ":" $2 ":" f }')
  # A parse that finds none would pass by checking none.
  [ "$seen" -ge 5 ]
  [ "${#bad[@]}" -eq 0 ] || {
    printf '%s\n' "${bad[@]}"
    false
  }
}

# Each line of a step's run: script where an expression (${{ ... }})
# begins that reads more than the job's matrix: "file:line: text". GitHub
# writes an expression's value into the script before bash reads it, so a
# value with a quote or a $( ) in it would run as code; through env: it is a
# variable's value and nothing more. A matrix's values are the workflow's
# own words.
#
# A run: value is its line and every line after it indented further, blank
# ones among them, as YAML scopes a value of any style: a block (| or >,
# with any indicators), a plain or a quoted value over lines. An expression
# may go on over lines. One that reads more is one that names anything but
# the matrix outside its strings ('...'): a context, whole (toJSON(inputs))
# or by index (inputs['tag']); a property (after a dot), a function (before
# a bracket), true, false and null are no names. A run: value this cannot
# read, an alias (*name) or a tag (!tag), is reported as one.
expressions_in_run() { # workflow...
  awk -v q="'" '
    function reads_more(body,   word, before, rest) {
      gsub(q "[^" q "]*" q, " ", body)
      while (match(body, /[A-Za-z_][A-Za-z0-9_-]*/)) {
        word = tolower(substr(body, RSTART, RLENGTH))
        before = RSTART > 1 ? substr(body, RSTART - 1, 1) : ""
        rest = substr(body, RSTART + RLENGTH)
        body = rest
        if (before ~ /[.0-9]/ || rest ~ /^[[:space:]]*\(/) continue
        if (word !~ /^(matrix|true|false|null)$/) return 1
      }
      return 0
    }
    function report() { if (!(at in told)) { told[at] = 1; print at } }
    # A line of a run: value, or the text after run: on its own line.
    function feed(text,   i, c) {
      for (i = 1; i <= length(text); i++) {
        if (!open) {
          if (substr(text, i, 3) == "${{") { open = 1; instring = 0; body = ""; at = FILENAME ":" FNR ": " $0; i += 2 }
          continue
        }
        c = substr(text, i, 1)
        if (c == q) instring = !instring
        if (!instring && substr(text, i, 2) == "}}") { open = 0; i++; if (reads_more(body)) report(); continue }
        body = body c
      }
      if (open) body = body " "
    }
    function done() { if (open) report(); inrun = open = 0 }
    FNR == 1 { done() }
    inrun && /^[[:space:]]*$/ { next }
    inrun { match($0, /^ */); if (RLENGTH > indent) { feed($0); next } done() }
    /^[[:space:]]*(-[[:space:]]+)?run:([[:space:]]|$)/ {
      match($0, /^[[:space:]]*(-[[:space:]]+)?/); indent = RLENGTH
      rest = $0; sub(/^[[:space:]]*(-[[:space:]]+)?run:[[:space:]]*/, "", rest)
      sub(/^&[^[:space:]]+[[:space:]]*/, "", rest)
      if (rest ~ /^[*!]/) { at = FILENAME ":" FNR ": " $0; report(); next }
      inrun = 1
      if (rest !~ /^[|>]/) feed(rest)
    }
    END { done() }' "$@"
}

@test "no step's script has an expression in it but the matrix's: what it reads comes through env:" {
  local found
  found=$(expressions_in_run $(workflows))
  [ -z "$found" ] || { echo "$found"; false; }
}

@test "the expression check finds one in a script, on one line or many, and not in env:, if: or a matrix's" {
  setup_scratch
  cat >"$SCRATCH/w.yml" <<'YML'
jobs:
  one:
    runs-on: ubuntu-latest
    strategy:
      matrix:
        disk: [plain, encrypted]
    steps:
      - run: echo "${{ inputs.tag }}"
      - name: Fine
        if: inputs.publish
        env:
          TAG: ${{ inputs.tag }}
        run: |
          echo "$TAG" --cpu ${{ matrix.cpu }} ${{ matrix.disk == 'encrypted' && '--encrypt' || '' }}

          tools/ci-setup --date "${{ needs.pin.outputs.arch_date }}"
      - name: Not 'fine.' at all
        run: >-
          echo ${{ format('{0}.', matrix.disk) }} ${{ matrix.disk == 'x' && github.event.issue.title || '' }}
      - run: echo done
        env:
          X: ${{ secrets.X }}
YML
  run expressions_in_run "$SCRATCH/w.yml"
  teardown_scratch
  [ "$status" -eq 0 ]
  [ "$output" = "$SCRATCH/w.yml:8:       - run: echo \"\${{ inputs.tag }}\"
$SCRATCH/w.yml:16:           tools/ci-setup --date \"\${{ needs.pin.outputs.arch_date }}\"
$SCRATCH/w.yml:19:           echo \${{ format('{0}.', matrix.disk) }} \${{ matrix.disk == 'x' && github.event.issue.title || '' }}" ]
}

# review177: each of these was missed, while the check claimed to find them.
@test "the expression check finds one in any form YAML and GitHub take, and reports a run: it cannot read" {
  setup_scratch
  cat >"$SCRATCH/w.yml" <<'YML'
jobs:
  one:
    runs-on: ubuntu-latest
    steps:
      - name: By index
        run: |
          echo "${{ inputs['candidate'] }}"
      - name: A whole context, in a function
        run: |
          echo '${{ toJSON(inputs) }}'
      - name: By index, in a function
        run: echo "${{ format('{0}', github['event']['issue']['title']) }}"
      - name: A plain value on the next line
        run:
          echo "${{ inputs.tag }}"
      - name: A block with an indentation indicator
        run: |2
            echo "${{ inputs.tag }}"
      - name: An expression over lines
        run: |
          echo "${{
            inputs.tag }}"
      - name: A quoted value over lines
        run: "echo
          ${{ Inputs.tag }}"
      - name: A context written in capitals
        run: echo ${{ GITHUB.ref }}
      - name: An alias
        run: *script
      - name: A tag
        run: !!str echo
      - name: The matrix's, in capitals too, a function's, a number and a string with braces
        run: |-
          echo ${{ MATRIX.cpu }} ${{ hashFiles('x') }} ${{ fromJSON('0x1F') }} ${{ 0x1F }} ${{ format('{{0}}', matrix.disk) }}
        env:
          A: ${{ inputs.tag }}
      - name: Not a run
        with:
          script: |
            ${{ inputs.tag }}
YML
  run expressions_in_run "$SCRATCH/w.yml"
  teardown_scratch
  [ "$status" -eq 0 ]
  [ "$output" = "$SCRATCH/w.yml:7:           echo \"\${{ inputs['candidate'] }}\"
$SCRATCH/w.yml:10:           echo '\${{ toJSON(inputs) }}'
$SCRATCH/w.yml:12:         run: echo \"\${{ format('{0}', github['event']['issue']['title']) }}\"
$SCRATCH/w.yml:15:           echo \"\${{ inputs.tag }}\"
$SCRATCH/w.yml:18:             echo \"\${{ inputs.tag }}\"
$SCRATCH/w.yml:21:           echo \"\${{
$SCRATCH/w.yml:25:           \${{ Inputs.tag }}\"
$SCRATCH/w.yml:27:         run: echo \${{ GITHUB.ref }}
$SCRATCH/w.yml:29:         run: *script
$SCRATCH/w.yml:31:         run: !!str echo" ]
}

# Each entry says how many tests may skip so, checked against the tests:
# a test given a copy of an allowed line would otherwise never run in CI
# either. One in setup skips each test of the file; one in another function
# skips the tests that call it, which text cannot count, and is refused.
# A line that starts with its skip, its guard elsewhere, would allow it
# under any guard; only needs' own line counts no tests.
@test "the allowed-skips check counts the tests each line may skip, and refuses a line with no guard on it" {
  setup_scratch
  mkdir -p "$SCRATCH/tests/unit/tools"
  cp "$REPO_ROOT/tests/unit/tools/silent-checks.awk" "$SCRATCH/tests/unit/tools/"
  sed 's/^TEST /@test /' >"$SCRATCH/tests/unit/a.bats" <<'BATS'
#!/usr/bin/env bats
setup() {
  [[ -n $card ]] || skip "no card here"
}
helper() {
  [[ -n $tool ]] || skip "no tool here"
}
TEST "x" {
  unshare -r true 2>/dev/null || skip "no user namespaces here"
}
TEST "y" {
  unshare -r true 2>/dev/null || skip "no user namespaces here"
  helper
}
TEST "z" {
  if [[ -z $x ]]; then
    skip "no x here"
  fi
}
BATS
  printf '%s\n' \
    'tests/unit/a.bats|3|[[ -n $card ]] || skip "no card here"|none in CI' \
    'tests/unit/a.bats|1|unshare -r true 2>/dev/null || skip "no user namespaces here"|CI makes none' \
    'tests/unit/a.bats|1|[[ -n $tool ]] || skip "no tool here"|none in CI' \
    'tests/unit/a.bats|1|skip "no x here"|its guard is the line above' \
    'tests/unit/a.bats|-|[[ -n $y ]] || skip "no y here"|none in CI' \
    'tests/unit/a.bats|two|[[ -n $z ]] || skip "no z here"|none in CI' >"$SCRATCH/tests/unit/allowed-skips.txt"
  REPO_ROOT=$SCRATCH run unallowed_skips
  teardown_scratch
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "tests/unit/a.bats|1|skip \"no x here\"|its guard is the line above: an allowed skip has its guard on its line: one that starts with the skip would allow it under any guard in the file" ]
  [ "${lines[1]}" = "tests/unit/a.bats|-|[[ -n \$y ]] || skip \"no y here\"|none in CI: only needs' own line counts no tests" ]
  [ "${lines[2]}" = "tests/unit/a.bats|two|[[ -n \$z ]] || skip \"no z here\"|none in CI: a line of allowed-skips.txt names a file, how many of its tests may skip so, the skip's line and why" ]
  [ "${lines[3]}" = "tests/unit/a.bats:6: an allowed skip is in a test, or in setup or setup_file, where the tests it skips can be counted; not in helper(): [[ -n \$tool ]] || skip \"no tool here\"" ]
  [ "${lines[4]}" = "tests/unit/a.bats|unshare -r true 2>/dev/null || skip \"no user namespaces here\": allowed-skips.txt lets 1 of the file's tests skip so, and 2 can" ]
  [ "${lines[5]}" = "tests/unit/a.bats|[[ -n \$tool ]] || skip \"no tool here\": allowed-skips.txt lets 1 of the file's tests skip so, and 0 can" ]
  [ "${lines[6]}" = "tests/unit/a.bats|[[ -n \$y ]] || skip \"no y here\": in allowed-skips.txt, and no test skips so" ]
  [ "${#lines[@]}" -eq 7 ]
}

# The tests the Tools step makes a locale for, as its comment names them,
# each need it (STRICT_TESTS): until 2026-12-05 two of the three named for
# en_US.UTF-8 ran as well without it, and in CI it was made for one.
@test "each test CI makes a locale for needs it" {
  local locale file line listed bad=()
  while read -r locale file; do
    listed=''
    for line in "${STRICT_TESTS[@]}"; do
      [[ ${line%%|*} != "$file" ]] || listed=${line#*|}
    done
    [[ " $listed " == *" $locale "* ]] ||
      bad+=("ci.yml makes $locale for $file, which STRICT_TESTS does not list with it: the test does not need it")
  done < <(awk '
    /^ *#/ { block = block " " $0; next }
    /^ *echo .* UTF-8. >\/etc\/locale\.gen$/ {
      locale = $2; sub(/^\047/, "", locale)
      n = split(block, word, /[ ()]+/)
      for (i = 1; i <= n; i++) if (word[i] ~ /^tests\//) print locale, word[i]
    }
    { block = "" }' "$REPO_ROOT/.github/workflows/ci.yml")
  ((${#bad[@]} == 0)) || { printf '%s\n' "${bad[@]}" >&2; return 1; }
  # And it read the three it names for en_US.UTF-8.
  [ "$(awk '/^ *#/ { b = b $0; next } /locale\.gen$/ { print b } { b = "" }' "$REPO_ROOT/.github/workflows/ci.yml" | grep -o 'tests/[^ )]*' | wc -l)" -eq 3 ]
}

# What bats skipped in CI's strict run, read from its report by
# tools/skips-check in the step right after, which fails on a skip whose
# file and words allowed-skips.txt does not have, or that more of the
# file's tests took than it allows: a skip from a variable, a $( ) or an
# eval, which the tests above cannot read. make test writes that report
# with tools/bats-report, which names each test's file.
@test "CI checks what bats skipped in each part of its strict run, in the step after it" {
  local ci=$REPO_ROOT/.github/workflows/ci.yml report after
  # Each unit part's report by a name of its own under out/tests, as the
  # tests job gathers every part's out/tests into one folder.
  report=$(sed -n 's|^ *run: sudo -u builder -H env NOVA_STRICT_TESTS=1 TMPDIR=/t CARGO_TARGET_DIR=target make test TEST_SHARD=.* TEST_LOG=out/tests BATS_REPORT=\(.*\)$|\1|p' "$ci")
  [ "$report" = 'out/tests/unit-${{ matrix.shard }}' ]
  # From the unit tests' run: line to the end of the step that checks.
  after=$(awk '/env NOVA_STRICT_TESTS=1 TMPDIR=\/t CARGO_TARGET_DIR=target make test .* BATS_REPORT=/ { on = 1; next }
    on && seen && /^      - / { exit }
    on { print; if (/skips-check/) seen = 1 }' "$ci")
  [ "$(grep -m1 '^ *run:' <<<"$after")" = "        run: sudo -u builder -H tools/skips-check $report/report.tap" ]
  # In every unit part, on its own report: skips-check counts each file's
  # skips, and each file runs in one part. A step that may fail without
  # failing the job, or that runs in another part or only now and then,
  # would check nothing.
  [ "$(grep -E '^ *(continue-on-error|if):' <<<"$after")" = "        if: matrix.part == 'unit'" ]
  # The report names each test's file, as skips-check needs.
  run make -s -n -C "$REPO_ROOT" test BATS_REPORT=/nonexistent/report
  [ "$status" -eq 0 ]
  [[ $output == *"BATS_REPORT_FILENAME=report.tap bats "*" --report-formatter "*"/tools/bats-report --output /nonexistent/report "* ]]
}

# shell-smoke skips the boot lock where the lock's PAM service is not in
# /etc, and fails under NOVA_STRICT_TESTS (tests/unit/tools/shell-smoke.bats):
# CI installs the service from the tree it tests, before it runs shell-smoke
# so, and a ci.yml that did not would fail there rather than pass with the
# lock never started.
@test "CI installs the boot lock's PAM service, and then runs shell-smoke strictly on that tree" {
  local ci=$REPO_ROOT/.github/workflows/ci.yml installed smoke
  installed=$(grep -n '^ *install -Dm644 -t /etc/pam\.d /tmp/nova-root/etc/pam\.d/nova-lock-password$' "$ci" | cut -d: -f1)
  smoke=$(grep -n '^ *sudo -u builder -H env NOVA_STRICT_TESTS=1 tools/shell-smoke --root /tmp/nova-root ' "$ci" | cut -d: -f1)
  [ -n "$installed" ]
  [ -n "$smoke" ]
  ((installed < smoke))
  # Each run of it is so.
  [ "$(grep -c 'tools/shell-smoke --root' "$ci")" -eq 1 ]
}

# profiles.bats gives a file another group of the runner's, and skips where
# there is none (a user namespace maps one alone): CI's builder has a second
# one, so the test runs there.
@test "CI's build user is in a group besides its own" {
  grep -qx ' *useradd -m -G users builder' "$REPO_ROOT/.github/workflows/ci.yml"
}
