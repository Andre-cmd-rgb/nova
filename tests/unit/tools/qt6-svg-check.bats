#!/usr/bin/env bats

# tools/qt6-svg-check: Nova's qt6-svg takes Arch's place only while Arch's is
# the very build packaging/qt6-svg is made from. A copy of the tool runs in a
# scratch tree with a PKGBUILD's version lines, beside a stand-in pacman that
# answers -Si and -Q with the version a test gives it. The workflows' steps
# that decide whether to build Nova's, or to go on without it, run there
# too, as GitHub runs them, with stand-ins for what they set up and build.

load ../test_helper

setup() {
  setup_scratch
  mkdir -p "$SCRATCH/tools" "$SCRATCH/packaging/qt6-svg" "$SCRATCH/bin"
  cp "$REPO_ROOT/tools/qt6-svg-check" "$SCRATCH/tools/"
  recipe 6.12.1 1.1
  # -Si qt6-svg too, as the release asked before it had the check.
  cat >"$SCRATCH/bin/pacman" <<'EOF'
#!/bin/bash
# pacman's stand-in: qt6-svg at $PACMAN_QT6_SVG, or none when that is empty;
# qt6-base at 6.12.1-1.
if [[ $* == '-Q qt6-base' ]]; then
  echo 'qt6-base 6.12.1-1'
  exit 0
fi
[[ -n ${PACMAN_QT6_SVG:-} ]] || { echo "error: package 'qt6-svg' was not found" >&2; exit 1; }
case "$*" in
  '-Si extra/qt6-svg' | '-Si qt6-svg') printf 'Repository      : extra\nName            : qt6-svg\nVersion         : %s\nDescription     : Classes for displaying the contents of SVG files\n' "$PACMAN_QT6_SVG" ;;
  '-Q qt6-svg') echo "qt6-svg $PACMAN_QT6_SVG" ;;
  *) echo "pacman's stand-in takes no $*" >&2; exit 2 ;;
esac
EOF
  # What the steps set up and build, saying they ran: build-package with
  # the pkgrel it found.
  cat >"$SCRATCH/tools/build-package" <<'EOF'
#!/bin/bash
echo "build-package $* $(/usr/bin/grep '^pkgrel=' "$1/PKGBUILD")" >>"$GITHUB_WORKSPACE/calls"
EOF
  printf '#!/bin/bash\necho "ci-setup $*" >>"$GITHUB_WORKSPACE/calls"\n' >"$SCRATCH/tools/ci-setup"
  printf '#!/bin/bash\necho "chown $*" >>"$GITHUB_WORKSPACE/calls"\n' >"$SCRATCH/bin/chown"
  chmod +x "$SCRATCH/bin/pacman" "$SCRATCH/bin/chown" "$SCRATCH/tools/build-package" "$SCRATCH/tools/ci-setup"
}

teardown() { teardown_scratch; }

recipe() { # _pkgver pkgrel [epoch]
  printf 'pkgname=qt6-svg\n_pkgver=%s\npkgver=${_pkgver/-/}\npkgrel=%s\n' "$1" "$2" >"$SCRATCH/packaging/qt6-svg/PKGBUILD"
  [[ -z ${3:-} ]] || echo "epoch=$3" >>"$SCRATCH/packaging/qt6-svg/PKGBUILD"
}
check() { # version mode
  PACMAN_QT6_SVG=$1 PATH="$SCRATCH/bin:$PATH" "$SCRATCH/tools/qt6-svg-check" "$2"
}

@test "Arch's build the PKGBUILD is made from passes, in the snapshot and installed alike" {
  for mode in snapshot installed; do
    run check 6.12.1-1 "$mode"
    [ "$status" -eq 0 ]
    [ "$output" = "qt6-svg-check: Arch's qt6-svg is 6.12.1-1, the build packaging/qt6-svg is made from" ]
  done
}

@test "a later pkgrel of Arch's, of the same Qt, fails: it may carry a fix a build from the tarball lacks" {
  # Arch's 6.9.2-2 cherry-picked two CVE fixes; a build from the 6.9.2
  # tarball as 6.9.2-2.1 would have replaced it without them.
  for mode in snapshot installed; do
    run check 6.12.1-2 "$mode"
    [ "$status" -eq 1 ]
    [ "$output" = "qt6-svg-check: Arch's qt6-svg is 6.12.1-2, and packaging/qt6-svg is made from 6.12.1-1: not Nova's, until the PKGBUILD is moved onto Arch's (docs/packaging.md, qt6-svg)" ]
  done
}

@test "another Qt, or Arch's own version with a revision, fails" {
  local version
  for version in 6.13.0-1 6.12.0-1 1:6.12.1-1 6.12.1-1.1 6.12.1-10; do
    run check "$version" snapshot
    [ "$status" -eq 1 ]
    [[ $output == "qt6-svg-check: Arch's qt6-svg is $version, and packaging/qt6-svg is made from 6.12.1-1: "* ]]
  done
}

@test "the PKGBUILD's pkgrel names Arch's: 2.3 is made from Arch's -2" {
  recipe 6.12.1 2.3
  run check 6.12.1-2 snapshot
  [ "$status" -eq 0 ]
  run check 6.12.1-1 snapshot
  [ "$status" -eq 1 ]
}

@test "Arch's pkgrel with a dot of its own, a rebuild, is read up to Nova's revision: 1.1.1 is made from Arch's -1.1" {
  recipe 6.12.1 1.1.1
  run check 6.12.1-1.1 snapshot
  [ "$status" -eq 0 ]
  [ "$output" = "qt6-svg-check: Arch's qt6-svg is 6.12.1-1.1, the build packaging/qt6-svg is made from" ]
  local version
  for version in 6.12.1-1 6.12.1-1.2 6.12.1-1.1.1; do
    run check "$version" snapshot
    [ "$status" -eq 1 ]
    [[ $output == "qt6-svg-check: Arch's qt6-svg is $version, and packaging/qt6-svg is made from 6.12.1-1.1: "* ]]
  done
}

@test "an epoch is read as pacman writes it: 0 is none, another goes before the version" {
  recipe 6.12.1 1.1 0
  run check 6.12.1-1 snapshot
  [ "$status" -eq 0 ]
  recipe 6.12.1 1.1 1
  run check 1:6.12.1-1 snapshot
  [ "$status" -eq 0 ]
  run check 6.12.1-1 snapshot
  [ "$status" -eq 1 ]
  [[ $output == *"packaging/qt6-svg is made from 1:6.12.1-1: "* ]]
  recipe 6.12.1 1.1 one
  run check 6.12.1-1 snapshot
  [ "$status" -eq 2 ]
  [ "$output" = "qt6-svg-check: epoch=one in packaging/qt6-svg/PKGBUILD is not a number" ]
}

@test "a pkgrel without Nova's revision, or a pacman that knows no qt6-svg, is no answer at all" {
  recipe 6.12.1 1
  run check 6.12.1-1 snapshot
  [ "$status" -eq 2 ]
  [ "$output" = "qt6-svg-check: pkgrel=1 in packaging/qt6-svg/PKGBUILD is not Arch's pkgrel, a dot, and Nova's revision (1.1)" ]
  local pkgrel
  for pkgrel in 1. .1 1..1 1.a; do
    recipe 6.12.1 "$pkgrel"
    run check 6.12.1-1 snapshot
    [ "$status" -eq 2 ]
  done
  recipe 6.12.1 1.1
  run check '' installed
  [ "$status" -eq 2 ]
  [ "$output" = "qt6-svg-check: pacman knows no qt6-svg (installed)" ]
  run check 6.12.1-1 both
  [ "$status" -eq 2 ]
}

@test "the repository's PKGBUILD has a pkgrel the check reads" {
  run env PATH="$SCRATCH/bin:$PATH" PACMAN_QT6_SVG=0-0 "$REPO_ROOT/tools/qt6-svg-check" snapshot
  [ "$status" -eq 1 ]
}

# The lines of the step named <name> in job <job> of .github/workflows/<file>.
step() { # file job name
  awk -v job="$2" -v name="$3" '
    function flush() { if (found) printf "%s", lines; lines = ""; found = 0 }
    /^jobs:/ { injobs = 1; next }
    injobs && /^  [A-Za-z0-9_-]+:[[:space:]]*$/ { flush(); injob = ($1 == job ":"); next }
    !injob { next }
    /^      - / { flush() }
    { lines = lines $0 "\n" }
    /^      (- |  )name: / { n = $0; sub(/^ *(- )?name: */, "", n); if (n == name) found = 1 }
    END { flush() }' "$REPO_ROOT/.github/workflows/$1"
}

# That step's run: script, as GitHub hands it to bash, written to
# <scratch>/step.sh: an expression in it (${{ ... }}) is the snapshot's
# date, the only one these steps have. Fails when the step has none.
take_step() { # file job name
  step "$@" | awk '
    /^        run: \|/ { inside = 1; next }
    inside && (/^          / || /^[[:space:]]*$/) { sub(/^          /, ""); print; next }
    inside { exit }' | sed -E 's#\$\{\{[^}]*\}\}#2026/12/01#g' >"$SCRATCH/step.sh"
  [ -s "$SCRATCH/step.sh" ]
}

# Runs <scratch>/step.sh in the scratch tree as GitHub runs a step whose
# shell is bash, with Arch's qt6-svg at <version>.
run_step() { # version
  (cd "$SCRATCH" && PACMAN_QT6_SVG=$1 GITHUB_WORKSPACE="$SCRATCH" GITHUB_OUTPUT="$SCRATCH/output" PATH="$SCRATCH/bin:$PATH" \
    bash --noprofile --norc -eo pipefail step.sh)
}

@test "the release builds Nova's qt6-svg on the snapshot's build it is made from, and writes no pkgrel in" {
  take_step release.yml qt6-svg 'Build qt6-svg'
  cp "$SCRATCH/packaging/qt6-svg/PKGBUILD" "$SCRATCH/PKGBUILD.before"
  run run_step 6.12.1-1
  [ "$status" -eq 0 ]
  grep -qx 'build-package packaging/qt6-svg out/pkgs pkgrel=1.1' "$SCRATCH/calls"
  cmp "$SCRATCH/PKGBUILD.before" "$SCRATCH/packaging/qt6-svg/PKGBUILD"
}

@test "the release builds nothing on a later pkgrel of Arch's or another Qt, and writes no pkgrel in" {
  local version
  take_step release.yml qt6-svg 'Build qt6-svg'
  cp "$SCRATCH/packaging/qt6-svg/PKGBUILD" "$SCRATCH/PKGBUILD.before"
  for version in 6.12.1-2 6.13.0-1; do
    rm -f "$SCRATCH/calls"
    run run_step "$version"
    grep -q '^ci-setup --date 2026/12/01$' "$SCRATCH/calls"
    fails grep -q '^build-package' "$SCRATCH/calls"
    cmp "$SCRATCH/PKGBUILD.before" "$SCRATCH/packaging/qt6-svg/PKGBUILD"
  done
}

@test "without that build the release fails, unless a run by hand asks for Arch's" {
  take_step release.yml qt6-svg 'Build qt6-svg'
  run run_step 6.12.1-2
  [ "$status" -eq 1 ]
  [[ $output == "::error::qt6-svg-check: Arch's qt6-svg is 6.12.1-2, and packaging/qt6-svg is made from 6.12.1-1: "*"arch_qt6_svg"* ]]
  ARCH_QT6_SVG=false run run_step 6.12.1-2
  [ "$status" -eq 1 ]
  ARCH_QT6_SVG=true run run_step 6.12.1-2
  [ "$status" -eq 0 ]
  [[ $output == "::warning::qt6-svg-check: Arch's qt6-svg is 6.12.1-2, "*"as the run asked (arch_qt6_svg)" ]]
  fails grep -q '^build-package' "$SCRATCH/calls"
  # No answer is no mismatch a run can ask past: here pacman knows no
  # qt6-svg, and the tool says so.
  ARCH_QT6_SVG=true run run_step ''
  [ "$status" -eq 1 ]
  [[ $output == *"qt6-svg-check: pacman knows no qt6-svg (snapshot)"* ]]
  # The step takes the run's input.
  step release.yml qt6-svg 'Build qt6-svg' | grep -qF 'ARCH_QT6_SVG: ${{ inputs.arch_qt6_svg }}'
}

@test "CI builds Nova's qt6-svg only on Arch's build it is made from" {
  local version
  take_step ci.yml check 'Qt SVG for this Qt'
  run run_step 6.12.1-1
  [ "$status" -eq 0 ]
  [ "$(cat "$SCRATCH/output")" = $'build=yes\nqt=6.12.1-1' ]
  for version in 6.12.1-2 6.13.0-1; do
    rm -f "$SCRATCH/output"
    run run_step "$version"
    [ "$status" -eq 0 ]
    [ "$(cat "$SCRATCH/output")" = build=no ]
    [[ $output == "::warning::qt6-svg-check: Arch's qt6-svg is $version, "* ]]
  done
  run run_step ''
  [ "$status" -eq 1 ]
}

# The snapshot a candidate's release will pin, yesterday's, by the date at
# either end of a step that may cross midnight.
yesterday() { date -u -d yesterday +%Y/%m/%d; }

@test "a candidate checks qt6-svg on yesterday's snapshot before its tag, and stops on another build unless asked for Arch's" {
  local wf=$REPO_ROOT/.github/workflows job before after
  job=$(sed -n '/^  qt6-svg:$/,/^  [a-z0-9-]*:$/p' "$wf/candidate.yml")
  [[ $job == *"uses: ./.github/workflows/qt6-svg.yml"* ]]
  [[ $job == *'stop: ${{ inputs.arch_qt6_svg != true }}'* ]]
  sed -n '/^  tag:$/,/needs:/p' "$wf/candidate.yml" | grep -qE '^    needs: \[.*\<qt6-svg\>.*\]$'
  sed -n '/^  release:$/,$p' "$wf/candidate.yml" | grep -qF 'arch_qt6_svg: ${{ inputs.arch_qt6_svg == true }}'
  take_step qt6-svg.yml check "Arch's qt6-svg is the build packaging/qt6-svg is made from"
  before=$(yesterday)
  STOP=true run run_step 6.12.1-1
  after=$(yesterday)
  [ "$status" -eq 0 ]
  [ "$output" = "qt6-svg-check: Arch's qt6-svg is 6.12.1-1, the build packaging/qt6-svg is made from" ]
  [ "$(cat "$SCRATCH/output")" = problem= ]
  grep -qx -e "ci-setup --date $before" -e "ci-setup --date $after" "$SCRATCH/calls"
  rm "$SCRATCH/output"
  STOP=true run run_step 6.12.1-2
  [ "$status" -eq 1 ]
  [[ $output == "::error title=Nova's qt6-svg::qt6-svg-check: Arch's qt6-svg is 6.12.1-2, "*"arch_qt6_svg"* ]]
  [[ $(cat "$SCRATCH/output") == "problem=qt6-svg-check: Arch's qt6-svg is 6.12.1-2, and packaging/qt6-svg is made from 6.12.1-1: "* ]]
  rm "$SCRATCH/output"
  STOP=false run run_step 6.12.1-2
  [ "$status" -eq 0 ]
  [[ $output == "::warning title=Nova's qt6-svg::qt6-svg-check: Arch's qt6-svg is 6.12.1-2, "* ]]
  [[ $(cat "$SCRATCH/output") == "problem=qt6-svg-check: Arch's qt6-svg is 6.12.1-2, "* ]]
  # No answer fails the run, whatever it was asked.
  STOP=false run run_step ''
  [ "$status" -eq 2 ]
  [[ $output == *"qt6-svg-check: pacman knows no qt6-svg (snapshot)"* ]]
}

@test "the release's repository has Nova's qt6-svg, unless the run asked for Arch's" {
  take_step release.yml repo "Nova's qt6-svg is there, unless the run asked for Arch's"
  mkdir -p "$SCRATCH/out/pkgs"
  # Another package's and Nova's qt6-svg's debug package are not it.
  touch "$SCRATCH/out/pkgs/nova-1.0.0-1-x86_64.pkg.tar.zst" "$SCRATCH/out/pkgs/qt6-svg-debug-6.12.1-1.1-x86_64.pkg.tar.zst"
  run run_step ''
  [ "$status" -eq 1 ]
  [ "$output" = "::error::no qt6-svg of Nova's among the packages, and the run did not ask for Arch's (arch_qt6_svg)" ]
  ARCH_QT6_SVG=false run run_step ''
  [ "$status" -eq 1 ]
  ARCH_QT6_SVG=true run run_step ''
  [ "$status" -eq 0 ]
  [[ $output == "::warning::no qt6-svg of Nova's: "*"(arch_qt6_svg)" ]]
  touch "$SCRATCH/out/pkgs/qt6-svg-6.12.1-1.1-x86_64.pkg.tar.zst"
  run run_step ''
  [ "$status" -eq 0 ]
  [ "$output" = "Nova's qt6-svg: qt6-svg-6.12.1-1.1-x86_64.pkg.tar.zst" ]
  step release.yml repo "Nova's qt6-svg is there, unless the run asked for Arch's" | grep -qF 'ARCH_QT6_SVG: ${{ inputs.arch_qt6_svg }}'
  # Before the repository is signed and made.
  sed -n '/^  repo:$/,/^  [a-z0-9-]*:$/p' "$REPO_ROOT/.github/workflows/release.yml" | grep -E '^      - name: ' | head -n 2 |
    diff - <(printf '      - name: %s\n' "Nova's qt6-svg is there, unless the run asked for Arch's" 'Sign into the [nova] repository')
}

# A candidate's [nova] repository, as promote reads it: nova.db, a tarball
# of a folder per package, served by a stand-in curl, beside a stand-in gh
# that hands out the candidate's release.toml.
candidate_repo() { # package...
  local dir=$SCRATCH/db name
  mkdir -p "$dir"
  for name in "$@"; do
    mkdir -p "$dir/$name"
    echo "%NAME%" >"$dir/$name/desc"
  done
  tar -czf "$SCRATCH/nova.db" -C "$dir" "$@"
  printf 'version = "1.1.0-rc.2"\narch_date = "2026/12/01"\nnova_repo = "https://packages.example/v1.1.0-rc.2"\n' >"$SCRATCH/release.toml"
  cat >"$SCRATCH/bin/gh" <<STUB
#!/bin/bash
[[ \$* == "release download v1.1.0-rc.2 --pattern release.toml --output -" ]] || { echo "gh's stand-in takes no \$*" >&2; exit 1; }
cat "$SCRATCH/release.toml"
STUB
  cat >"$SCRATCH/bin/curl" <<STUB
#!/bin/bash
[[ \${*: -1} == https://packages.example/v1.1.0-rc.2/nova.db && -f "$SCRATCH/nova.db" ]] || exit 22
cat "$SCRATCH/nova.db"
STUB
  chmod +x "$SCRATCH/bin/gh" "$SCRATCH/bin/curl"
}

@test "promote asks no one for Arch's qt6-svg: it has it only where the candidate's repository does" {
  local wf=$REPO_ROOT/.github/workflows
  fails grep -q arch_qt6_svg <(sed -n '/^on:/,/^jobs:/p' "$wf/promote.yml")
  sed -n '/^  release:$/,$p' "$wf/promote.yml" | grep -qF "arch_qt6_svg: \${{ needs.tag.outputs.arch_qt6_svg == 'true' }}"
  sed -n '/^  tag:$/,/^    steps:$/p' "$wf/promote.yml" | grep -qF 'arch_qt6_svg: ${{ steps.qt6-svg.outputs.arch_qt6_svg }}'
  # Read before the final tag is made.
  step promote.yml tag "Whether the candidate has Nova's qt6-svg" | grep -qx '      - id: qt6-svg'
  sed -n '/^  tag:$/,/^  [a-z0-9-]*:$/p' "$wf/promote.yml" | grep -nE '^      - id: (qt6-svg|tag)$' | cut -d: -f2- |
    diff - <(printf '      - id: %s\n' qt6-svg tag)
  take_step promote.yml tag "Whether the candidate has Nova's qt6-svg"
  candidate_repo nova-1.1.0rc.2-1 qt6-svg-6.12.1-1.1 quickshell-0.3.2-1.601200104
  CANDIDATE=v1.1.0-rc.2 run run_step ''
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
  [ "$(cat "$SCRATCH/output")" = arch_qt6_svg=false ]
  rm "$SCRATCH/output"
  candidate_repo nova-1.1.0rc.2-1 qt6-svg-debug-6.12.1-1.1 quickshell-0.3.2-1.601200104
  CANDIDATE=v1.1.0-rc.2 run run_step ''
  [ "$status" -eq 0 ]
  [[ $output == "::warning::v1.1.0-rc.2 has Arch's qt6-svg, without Nova's patch (it was cut with arch_qt6_svg), "* ]]
  [ "$(cat "$SCRATCH/output")" = arch_qt6_svg=true ]
  # A repository it cannot read is no answer.
  rm "$SCRATCH/output" "$SCRATCH/nova.db"
  CANDIDATE=v1.1.0-rc.2 run run_step ''
  [ "$status" -ne 0 ]
  [ ! -e "$SCRATCH/output" ]
  # A nova_repo that is not a release's folder of an https:// host goes to
  # no curl.
  candidate_repo qt6-svg-6.12.1-1.1
  printf '#!/bin/bash\necho "curl $*" >>"%s/calls"\nexit 22\n' "$SCRATCH" >"$SCRATCH/bin/curl"
  local repo
  for repo in 'file:///etc/passwd' 'http://packages.example/v1.1.0-rc.2' 'https://packages.example/v1.1.0-rc.2 -o /tmp/x' \
    'https://packages.example/other/v1.1.0-rc.2' 'https://packages.example/v1.1.0-rc.2/../x'; do
    sed -i "s#^nova_repo = .*#nova_repo = \"$repo\"#" "$SCRATCH/release.toml"
    CANDIDATE=v1.1.0-rc.2 run run_step ''
    [ "$status" -eq 1 ]
    [[ $output == "::error::v1.1.0-rc.2's release.toml has no nova_repo of a release's folder: '$repo'" ]]
  done
  fails grep -q '^curl' "$SCRATCH/calls"
  # The input is a candidate's tag before gh or git hears it: -R would
  # take gh to another repository.
  sed -n '/^  tag:$/,/^  [a-z0-9-]*:$/p' "$wf/promote.yml" | grep -E '^      - (name|id): ' | grep -m 2 -E "candidate's tag|qt6-svg" |
    diff - <(printf '%s\n' "      - name: The input is a candidate's tag" '      - id: qt6-svg')
  take_step promote.yml tag "The input is a candidate's tag"
  local candidate
  for candidate in '-R x/y' '--repo=x/y' 'v1.1.0' 'v1.1.0-rc.2 -R x/y' 'v1.1.0-rc.2/../x'; do
    CANDIDATE=$candidate run run_step ''
    [ "$status" -eq 1 ]
    [ "$output" = "::error::$candidate is not a candidate tag" ]
  done
  CANDIDATE=v1.1.0-rc.2 run run_step ''
  [ "$status" -eq 0 ]
}

# daily.yml's issue on qt6-svg.yml's answer, against a stand-in gh that
# keeps the calls, lists the issues in <scratch>/issues and shows the open
# one's body from <scratch>/body.
issue_step() { # problem run
  (cd "$SCRATCH" && PROBLEM=$1 RUN=$2 GITHUB_WORKSPACE="$SCRATCH" PATH="$SCRATCH/bin:$PATH" bash --noprofile --norc -eo pipefail step.sh)
}

@test "every day an issue says while Arch's qt6-svg is another build, and closes once it is that one again" {
  local title="Arch's qt6-svg is not the build packaging/qt6-svg is made from" problem body
  problem="qt6-svg-check: Arch's qt6-svg is 6.12.1-2, and packaging/qt6-svg is made from 6.12.1-1: not Nova's"
  sed -n '/^  qt6-svg:$/,/^  [a-z0-9-]*:$/p' "$REPO_ROOT/.github/workflows/daily.yml" | grep -qx '      stop: false'
  step daily.yml qt6-svg-issue 'Open, update or close the qt6-svg issue' | grep -qF 'PROBLEM: ${{ needs.qt6-svg.outputs.problem }}'
  take_step daily.yml qt6-svg-issue 'Open, update or close the qt6-svg issue'
  cat >"$SCRATCH/bin/gh" <<'STUB'
#!/bin/bash
printf 'gh %s\n' "$*" | head -n 1 >>"$GITHUB_WORKSPACE/calls"
case "$1 $2" in
  'issue list') cat "$GITHUB_WORKSPACE/issues" ;;
  'issue view') cat "$GITHUB_WORKSPACE/body" ;;
  'issue create') printf '%s\n' "$@" | sed -n '/^--body$/,$p' | sed 1d >"$GITHUB_WORKSPACE/body" ;;
esac
STUB
  chmod +x "$SCRATCH/bin/gh"
  echo '[]' >"$SCRATCH/issues"
  run issue_step '' https://runs/1
  [ "$status" -eq 0 ]
  [ "$(cat "$SCRATCH/calls")" = "gh issue list --state open --author app/github-actions --limit 100 --json number,title" ]
  rm "$SCRATCH/calls"
  run issue_step "$problem" https://runs/1
  [ "$status" -eq 0 ]
  grep -qxF "gh issue create --title $title --body Yesterday's Arch snapshot has another qt6-svg ([the check](https://runs/1)):" "$SCRATCH/calls"
  grep -qxF "> $problem" "$SCRATCH/body"
  # The same build the next day: nothing new to say.
  printf '[{"number":7,"title":"%s"}]\n' "$title" >"$SCRATCH/issues"
  rm "$SCRATCH/calls"
  run issue_step "$problem" https://runs/2
  [ "$status" -eq 0 ]
  [ "$(sed 1d "$SCRATCH/calls")" = "gh issue view 7 --json body --jq .body" ]
  # Another: the body, and a comment that notifies.
  rm "$SCRATCH/calls"
  run issue_step "${problem/6.12.1-2/6.12.1-3}" https://runs/3
  [ "$status" -eq 0 ]
  grep -q '^gh issue edit 7 --body ' "$SCRATCH/calls"
  grep -qxF "gh issue comment 7 --body Arch's qt6-svg moved again ([the check](https://runs/3))." "$SCRATCH/calls"
  # The same build as the PKGBUILD's again: closed.
  rm "$SCRATCH/calls"
  run issue_step '' https://runs/4
  [ "$status" -eq 0 ]
  grep -qxF "gh issue close 7 --comment Arch's is that build again ([the check](https://runs/4))." "$SCRATCH/calls"
}

@test "a candidate cut with Arch's qt6-svg tells CI, where svg-files alone may then skip, while Arch's is another build" {
  local wf=$REPO_ROOT/.github/workflows arch built
  sed -n '/^  ci:$/,/^  [a-z0-9-]*:$/p' "$wf/candidate.yml" | grep -qF 'arch_qt6_svg: ${{ inputs.arch_qt6_svg == true }}'
  # ci.yml takes it from a caller alone; a push and a pull request run as
  # they did, and it names no secret.
  sed -n '/^on:/,/^permissions:/p' "$wf/ci.yml" | grep -E '^  [a-z_]+:' |
    diff - <(printf '  %s\n' 'push:' 'pull_request:' 'workflow_call:')
  sed -n '/^  push:/,/^  pull_request:/p' "$wf/ci.yml" | grep -qx '    branches: \[main\]'
  fails grep -q 'secrets\.' "$wf/ci.yml"
  step ci.yml check "Shell logic and the bar's panels" | grep -qF 'ARCH_QT6_SVG: ${{ inputs.arch_qt6_svg }}'
  step ci.yml check "Shell logic and the bar's panels" | grep -qF 'NOVAS_QT_SVG: ${{ steps.qtsvg.outputs.build }}'
  take_step ci.yml check "Shell logic and the bar's panels"
  # sudo as CI's: the user's environment left behind. The runner says how
  # strictly, and which tests, it was asked to run.
  printf '#!/bin/bash\n[[ "$1 $2 $3" == "-u builder -H" ]] || exit 9\nshift 3\nexec env -i PATH="$PATH" GITHUB_WORKSPACE="$GITHUB_WORKSPACE" "$@"\n' >"$SCRATCH/bin/sudo"
  mkdir -p "$SCRATCH/tests/qml"
  printf '#!/bin/bash\necho "strict=$(printenv NOVA_STRICT_TESTS) $*" >>"$GITHUB_WORKSPACE/calls"\n' >"$SCRATCH/tests/qml/run"
  chmod +x "$SCRATCH/bin/sudo" "$SCRATCH/tests/qml/run"
  touch "$SCRATCH/tests/qml/bar-test.qml" "$SCRATCH/tests/qml/svg-files-test.qml" "$SCRATCH/tests/qml/tray-test.qml"
  for arch in '' false true; do
    for built in yes no; do
      [[ $arch$built != trueno ]] || continue
      rm -f "$SCRATCH/calls"
      ARCH_QT6_SVG=$arch NOVAS_QT_SVG=$built run run_step ''
      [ "$status" -eq 0 ]
      [ "$(cat "$SCRATCH/calls")" = "strict=1 --root /tmp/nova-root" ]
    done
  done
  rm -f "$SCRATCH/calls"
  ARCH_QT6_SVG=true NOVAS_QT_SVG=no run run_step ''
  [ "$status" -eq 0 ]
  [[ $output == "::warning::svg-files may skip: "*"(arch_qt6_svg)" ]]
  [ "$(cat "$SCRATCH/calls")" = "strict=1 --root /tmp/nova-root bar tray
strict= --root /tmp/nova-root svg-files" ]
}

@test "a candidate checks and builds on one date: its recipes, qt6-svg and release take the same" {
  local wf=$REPO_ROOT/.github/workflows job block
  for job in recipes qt6-svg release; do
    block=$(sed -n "/^  $job:\$/,/^  [a-z0-9-]*:\$/p" "$wf/candidate.yml")
    [[ $block == *'arch_date: ${{ needs.date.outputs.arch_date }}'* ]]
    grep -qE '^    needs: (date|\[date, [a-z0-9, -]+\])$' <<<"$block"
  done
  take_step candidate.yml date "Yesterday's date"
  run run_step ''
  [ "$status" -eq 0 ]
  grep -qx -e "arch_date=$(yesterday)" "$SCRATCH/output"
  # qt6-svg.yml sets up the snapshot of the date it is given.
  step qt6-svg.yml check "Arch's qt6-svg is the build packaging/qt6-svg is made from" | grep -qF 'ARCH_DATE: ${{ inputs.arch_date }}'
  take_step qt6-svg.yml check "Arch's qt6-svg is the build packaging/qt6-svg is made from"
  ARCH_DATE=2026/11/30 STOP=true run run_step 6.12.1-1
  [ "$status" -eq 0 ]
  grep -qx 'ci-setup --date 2026/11/30' "$SCRATCH/calls"
}
