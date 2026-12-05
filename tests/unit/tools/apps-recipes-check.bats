#!/usr/bin/env bats

# tools/apps-recipes-check: every optional dependency of an Arch app on the
# App Center's front page has a with or a skip. Real pacman, on repositories
# of the test's own, and a catalog program that lists the front page as the
# test says.

load ../test_helper

check=$REPO_ROOT/tools/apps-recipes-check

setup() {
  setup_scratch
  command -v pacman >/dev/null && command -v bsdtar >/dev/null || needs "pacman and bsdtar"
  mkdir -p "$SCRATCH/db/sync" "$SCRATCH/repo" "$SCRATCH/swcatalog/xml"
  # The front page: the apps the featured file names, each a package of the
  # same name; the catalog program sees nothing else (env -i).
  cat >"$SCRATCH/catalog" <<'EOF'
#!/bin/bash
mkdir -p "$NOVA_APPS_CACHE"
jq -R -s '{apps: [split("\n")[] | select(length > 0) | {id: ., featured: "play", sources: [{kind: "arch", package: .}]}]
  + [{id: "not.featured", sources: [{kind: "arch", package: "elsewhere"}]}]}' \
  <(awk '!/^#/ && NF { print $2 }' "$NOVA_PATH/apps/featured") >"$NOVA_APPS_CACHE/catalog.json"
echo "$NOVA_APPS_CACHE/catalog.json"
EOF
  chmod +x "$SCRATCH/catalog"
  : >"$SCRATCH/featured"
}

teardown() { teardown_scratch; }

front() { printf 'popular %s\n' "$@" >"$SCRATCH/featured"; }

package() { # name [depends] [optdepends] [provides], each a space-separated list
  local dir=$SCRATCH/repo/$1-1-1
  mkdir -p "$dir"
  printf '%%NAME%%\n%s\n\n%%VERSION%%\n1-1\n\n%%ARCH%%\nany\n\n%%FILENAME%%\n%s-1-1-any.pkg.tar\n\n' "$1" "$1" >"$dir/desc"
  field "$dir" DEPENDS "${2:-}" ''
  field "$dir" OPTDEPENDS "${3:-}" ': what it is for'
  field "$dir" PROVIDES "${4:-}" ''
}

field() { # dir name list suffix
  local word
  [[ -n $3 ]] || return 0
  {
    printf '%%%s%%\n' "$2"
    for word in $3; do printf '%s%s\n' "$word" "$4"; done
    echo
  } >>"$1/desc"
}

run_check() { # recipe text
  printf '%s\n' "$1" >"$SCRATCH/recipes"
  (cd "$SCRATCH/repo" && bsdtar -czf "$SCRATCH/db/sync/extra.db" -- *)
  bsdtar -czf "$SCRATCH/db/sync/core.db" --files-from /dev/null
  cp "$SCRATCH/db/sync/core.db" "$SCRATCH/db/sync/multilib.db"
  run "$check" --dbpath "$SCRATCH/db" --swcatalog "$SCRATCH/swcatalog" --catalog "$SCRATCH/catalog" \
    --recipes "$SCRATCH/recipes" --featured "$SCRATCH/featured"
}

@test "every optional dependency decided: by a with, a skip, the app's own dependencies or what a with provides" {
  package player 'libplayer' 'plugins docs libplayer spell-dictionary'
  package libplayer
  package plugins
  package docs
  package spell-en '' '' 'spell-dictionary'
  front player
  run_check $'player with plugins spell-en # comment\nplayer skip docs'
  [ "$status" -eq 0 ]
  [ "$output" = "apps-recipes-check: 1 apps from Arch on the front page, every optional dependency decided" ]
}

@test "an optional dependency nothing decides is named, with the app" {
  package player '' 'plugins docs'
  package plugins
  package docs
  front player
  run_check 'player with plugins'
  [ "$status" -eq 1 ]
  [[ $output == *"player: nothing decides its optional dependency docs (a with or a skip)"* ]]
  [[ $output != *plugins\ \(a* ]]
}

@test "a with or a recipe's app not in the repositories, and a skip that is no optional dependency any more" {
  package player '' 'plugins'
  package plugins
  front player
  run_check $'player with plugins gone\nplayer skip dropped\nvanished with plugins'
  [ "$status" -eq 1 ]
  [[ $output == *"player: with gone, which is not in the repositories"* ]]
  [[ $output == *"player: skip dropped, which is not one of its optional dependencies"* ]]
  [[ $output == *"vanished: a recipe names it, and it is not in the repositories"* ]]
}

@test "an app off the front page needs no decisions, but its recipe is still checked" {
  package elsewhere '' 'extra-thing'
  package extra-thing
  package player
  front player
  run_check 'elsewhere skip not-optional'
  [ "$status" -eq 1 ]
  [[ $output == *"elsewhere: skip not-optional"* ]]
  [[ $output != *extra-thing* ]]
  run_check ''
  [ "$status" -eq 0 ]
}

@test "a pacman that fails partway is the check's failure (2), never the recipes' (1), which CI only warns of" {
  package player 'libplayer'
  package libplayer
  front player
  # pacman as with a database it cannot read halfway: what the app brings in
  # is not read (gives, asked of several packages at once).
  mkdir -p "$SCRATCH/bin"
  cat >"$SCRATCH/bin/pacman" <<'EOF'
#!/bin/bash
# Each -Si of more than one package fails.
args=$*
if [[ $args == *"-Si -- "* ]]; then
  names=${args#*-Si -- }
  [[ $names != *" "* ]] || exit 1
fi
exec /usr/bin/pacman "$@"
EOF
  chmod +x "$SCRATCH/bin/pacman"
  PATH="$SCRATCH/bin:$PATH" run_check ''
  [ "$status" -eq 2 ]
  [[ $output == *"the check did not run to its end"* ]]
}

@test "without its inputs it says which is missing, and it takes no other arguments" {
  # The test's catalog program: the check reaches the databases whether or
  # not cargo has built the real one.
  run "$check" --catalog "$SCRATCH/catalog" --dbpath "$SCRATCH/none"
  [ "$status" -eq 2 ]
  [[ $output == *"core.db"* ]]
  run "$check" --bogus
  [ "$status" -eq 2 ]
  run "$check" --help
  [ "$status" -eq 0 ]
  [[ $output == *"--flathub"* ]]
}

# Where it stops a release: against the snapshot the release pins, the
# packages its systems install apps from, before anything is published; and
# where it stops a candidate, before its tag (recipes.yml, for both).
@test "the release runs it on the snapshot it pins, and publishes only once it passes" {
  local wf=$REPO_ROOT/.github/workflows job
  job=$(sed -n '/^  recipes:$/,/^  [a-z-]*:$/p' "$wf/release.yml")
  [[ $job == *"needs: pin"* ]]
  [[ $job == *"uses: ./.github/workflows/recipes.yml"* ]]
  [[ $job == *'arch_date: ${{ needs.pin.outputs.arch_date }}'* ]]
  sed -n '/^  publish:$/,/needs:/p' "$wf/release.yml" | grep -qE '^    needs: \[.*\<recipes\>.*\]$'
  grep -qF 'tools/ci-setup --date "${ARCH_DATE:-$(date -u -d yesterday +%Y/%m/%d)}"' "$wf/recipes.yml"
  grep -qF 'tools/apps-recipes-check --flathub' "$wf/recipes.yml"
  sed -n '/^  tag:$/,/needs:/p' "$wf/candidate.yml" | grep -qE '^    needs: \[.*\<recipes\>.*\]$'
}

# A step's own script, as the workflow has it: what its `run:` says, a block
# (`run: |`) or a line, and nothing past the end of the step, which is the next
# step (a list item as far in) or anything further out.
step_script() { # workflow file, step name
  awk -v name="$2" '
    function indent(s) { match(s, /^ */); return RLENGTH }
    !found && /^ *- / { item = indent($0) }
    !found && /^ *(- )?name: / {
      text = $0; sub(/^ *(- )?name: /, "", text)
      if (text == name) { found = 1; step = item }
      next
    }
    !found { next }
    inrun && /^ *$/ { print ""; next }
    inrun && indent($0) > run { print substr($0, run + 3); next }
    inrun { exit }
    /^ *$/ { next }
    indent($0) <= step { exit }
    /^ *run: *\|-? *$/ { inrun = 1; run = indent($0); next }
    /^ *run: / { sub(/^ *run: */, ""); print; exit }
  ' "$1"
}

@test "a step's script is its own run, and nothing of the steps after it" {
  cat >"$SCRATCH/w.yml" <<'YML'
jobs:
  check:
    steps:
      - name: Line
        run: echo line
      - name: Block
        run: |
          echo one

          echo two
        env:
          A: b
      - id: named
        name: Later
        uses: actions/checkout@0000000000000000000000000000000000000000
      - name: After
        run: |
          echo after
  other:
    steps:
      - name: Last
        run: echo last
YML
  [ "$(step_script "$SCRATCH/w.yml" Line)" = "echo line" ]
  [ "$(step_script "$SCRATCH/w.yml" Block)" = $'echo one\n\necho two' ]
  [ -z "$(step_script "$SCRATCH/w.yml" Later)" ]
  [ "$(step_script "$SCRATCH/w.yml" Last)" = "echo last" ]
  [ -z "$(step_script "$SCRATCH/w.yml" Missing)" ]
}

# Runs a recipes step of a workflow as GitHub runs it (bash -eo pipefail), in
# a checkout of stand-ins: sudo runs its command as is; flatpak says each call
# and, for a command (remote-add, update) whose file $SCRATCH/flatpak-<command>
# says so, fails, hangs, or takes the seconds it says and is done (when its
# time limit lets it; else it hangs); with $SCRATCH/flatpak-broken it fails on every
# call, as one missing a library does, and with $SCRATCH/no-flatpak there is
# none; timeout says the time it was given and runs the real one with a
# second; sleep and the setup's commands do nothing; and
# tools/apps-recipes-check says each call (its arguments, a line) and exits
# with what $SCRATCH/recipes-status holds. The clock, `date +%s`, is the
# test's own ($SCRATCH/clock, from 1800000000): a call that timeout ends has
# taken all the time it was given, and a sleep its seconds, while what runs
# at once takes none. Nothing else is on its PATH but
# the few commands of this computer's that the step and the stand-ins use,
# so this computer's own flatpak is never run. What the step writes in /tmp
# goes to $SCRATCH/tmp.
run_step() { # workflow, step name
  local bin=$SCRATCH/bin sys=$SCRATCH/sys work=$SCRATCH/work tool
  mkdir -p "$bin" "$sys" "$work/tools" "$SCRATCH/tmp"
  step_script "$REPO_ROOT/.github/workflows/$1" "$2" | sed "s#/tmp/#$SCRATCH/tmp/#g" >"$SCRATCH/step"
  grep -q 'tools/apps-recipes-check' "$SCRATCH/step"
  fails grep -q '/tmp/' <(sed "s#$SCRATCH/tmp/##g" "$SCRATCH/step")
  for tool in bash env cat sed tee; do ln -sfn "$(command -v "$tool")" "$sys/$tool"; done
  printf '#!/bin/bash\n[[ $1 != -u ]] || shift 2\n[[ $1 != -H ]] || shift\nexec "$@"\n' >"$bin/sudo"
  cat >"$bin/flatpak" <<'EOF'
#!/bin/bash
echo "flatpak $*" >>"$SCRATCH/calls"
if [[ -e $SCRATCH/flatpak-broken ]]; then
  echo "flatpak: error while loading shared libraries: libostree-1.so.1: cannot open shared object file: No such file or directory" >&2
  exit 127
fi
case $(cat "$SCRATCH/flatpak-$2" 2>/dev/null) in
  fails) echo "error: Error updating appstream2: No such ref 'appstream2/x86_64' in remote flathub" >&2; exit 1 ;;
  hangs) exec /usr/bin/sleep 600 ;;
  [0-9]*)
    took=$(cat "$SCRATCH/flatpak-$2")
    ((took <= TEST_LIMIT)) || exec /usr/bin/sleep 600
    echo $(($(cat "$SCRATCH/clock") + took)) >"$SCRATCH/clock"
    ;;
esac
EOF
  cat >"$bin/timeout" <<'EOF'
#!/bin/bash
[[ $1 != -k ]] || shift 2
echo "timeout $1" >>"$SCRATCH/calls"
given=$1 status=0
shift
# 0 would be no limit at all.
((given >= 1)) || { echo "timeout: $given is no time limit" >&2; exit 125; }
TEST_LIMIT=$given /usr/bin/timeout -k 1 1 "$@" || status=$?
((status != 124)) || echo $(($(cat "$SCRATCH/clock") + given)) >"$SCRATCH/clock"
exit "$status"
EOF
  cat >"$bin/date" <<'EOF'
#!/bin/bash
[[ $* == +%s ]] || exec /usr/bin/date "$@"
cat "$SCRATCH/clock"
EOF
  printf '#!/bin/sh\necho "sleep $*" >>"$SCRATCH/calls"\necho $(($(cat "$SCRATCH/clock") + $1)) >"$SCRATCH/clock"\n' >"$bin/sleep"
  printf '#!/bin/sh\n' >"$bin/chown"
  printf '#!/bin/sh\n' >"$bin/cargo"
  printf '#!/bin/sh\n' >"$work/tools/ci-setup"
  printf '#!/bin/sh\necho "check $*" >>"$SCRATCH/calls"\nexit "$(cat "$SCRATCH/recipes-status" 2>/dev/null || echo 0)"\n' \
    >"$work/tools/apps-recipes-check"
  chmod +x "$bin"/* "$work"/tools/*
  [[ ! -e $SCRATCH/no-flatpak ]] || rm "$bin/flatpak"
  : >"$SCRATCH/calls"
  echo 1800000000 >"$SCRATCH/clock"
  run env -C "$work" PATH="$bin:$sys" SCRATCH="$SCRATCH" GITHUB_OUTPUT="$SCRATCH/output" \
    ARCH_DATE=2026/12/04 STOP=true bash --noprofile --norc -eo pipefail "$SCRATCH/step"
}

# Flathub out of reach is no fault of a push: CI checks the recipes without
# its catalog, and says so. A recipe's own failure still counts, and the
# release's check (recipes.yml) still stops without Flathub.
@test "CI checks the recipes without Flathub when it cannot be reached, with a warning; the release's check stops" {
  run_step ci.yml "The App Center's recipes"
  [ "$status" -eq 0 ]
  grep -qxF "check --flathub $SCRATCH/tmp/flathub" "$SCRATCH/calls"
  [[ $output != *"::warning"* ]]

  echo fails >"$SCRATCH/flatpak-update"
  run_step ci.yml "The App Center's recipes"
  [ "$status" -eq 0 ]
  [[ $output == *"::warning title=The App Center's recipes::Flathub's catalog could not be fetched (three tries at most, five minutes in all)"* ]]
  [ "$(grep -c '^flatpak .* update ' "$SCRATCH/calls")" -eq 3 ]
  [ "$(grep -c '^sleep 30$' "$SCRATCH/calls")" -eq 2 ]
  [ "$(grep '^check' "$SCRATCH/calls")" = "check " ]

  echo 1 >"$SCRATCH/recipes-status"
  run_step ci.yml "The App Center's recipes"
  [ "$status" -eq 0 ]
  [[ $output == *"::warning title=The App Center's recipes::today's Arch has what the recipes do not decide"* ]]
  echo 2 >"$SCRATCH/recipes-status"
  run_step ci.yml "The App Center's recipes"
  [ "$status" -eq 2 ]

  rm "$SCRATCH/recipes-status"
  run_step recipes.yml "Check them"
  [ "$status" -eq 1 ]
  [[ $(cat "$SCRATCH/calls") != *check* ]]
  rm "$SCRATCH/flatpak-update"
  run_step recipes.yml "Check them"
  [ "$status" -eq 0 ]
  grep -qxF "check --flathub $SCRATCH/tmp/flathub" "$SCRATCH/calls"
  [ -e "$SCRATCH/tmp/recipes.out" ]
}

# Adding Flathub reaches it too, and a server that stalls holds flatpak: each
# flatpak call has two minutes at most, and adding is tried again with the
# fetch. A Flathub that stalls is tried twice in CI, which gives it five
# minutes in all (the next test).
@test "a Flathub that refuses to be added, or stalls, is out of reach too: three tries, each call timed" {
  local mode command tries
  for command in remote-add update; do
    for mode in fails hangs; do
      rm -f "$SCRATCH"/flatpak-*
      echo "$mode" >"$SCRATCH/flatpak-$command"
      run_step ci.yml "The App Center's recipes"
      [ "$status" -eq 0 ] || { echo "$command $mode: $output"; false; }
      [[ $output == *"::warning title=The App Center's recipes::Flathub's catalog could not be fetched (three tries at most, five minutes in all)"* ]]
      [ "$(grep '^check' "$SCRATCH/calls")" = "check " ]
      tries=3
      [[ $mode == fails ]] || tries=2
      [ "$(grep -c "^flatpak --user $command " "$SCRATCH/calls")" -eq "$tries" ]
      [ "$(grep -cE '^timeout ([1-9][0-9]?|1[01][0-9]|120)$' "$SCRATCH/calls")" -eq "$(grep -c '^flatpak ' "$SCRATCH/calls")" ]
      run_step recipes.yml "Check them"
      [ "$status" -eq 1 ]
      [[ $(cat "$SCRATCH/calls") != *check* ]]
      [ "$(grep -c "^flatpak --user $command " "$SCRATCH/calls")" -eq 3 ]
      [ "$(grep -c '^timeout 120$' "$SCRATCH/calls")" -eq "$(grep -c '^flatpak ' "$SCRATCH/calls")" ]
    done
  done
}

# flatpak itself missing, or there and broken, is the push's fault (the Tools
# step installs it), not Flathub's: CI's step stops before it tries Flathub,
# rather than warn and check without it on every run. The release's check
# stops as it did, after its three tries.
@test "CI's recipes step stops when flatpak itself does not run, and the release's check still stops" {
  local how
  for how in no-flatpak flatpak-broken; do
    rm -f "$SCRATCH/no-flatpak" "$SCRATCH/flatpak-broken"
    touch "$SCRATCH/$how"
    run_step ci.yml "The App Center's recipes"
    [ "$status" -ne 0 ] || { echo "$how: $output"; false; }
    [[ $output == *"::error title=The App Center's recipes::flatpak itself does not run"* ]]
    [[ $output != *"::warning"* ]]
    [[ $(cat "$SCRATCH/calls") != *check* ]]
    fails grep -q -- '--user' "$SCRATCH/calls"
    run_step recipes.yml "Check them"
    [ "$status" -eq 1 ]
    [[ $(cat "$SCRATCH/calls") != *check* ]]
  done
  # flatpak there and working: its version first, then Flathub.
  rm "$SCRATCH/flatpak-broken"
  run_step ci.yml "The App Center's recipes"
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p "$SCRATCH/calls")" = "timeout 120" ]
  [ "$(sed -n 2p "$SCRATCH/calls")" = "flatpak --version" ]
  grep -qxF "check --flathub $SCRATCH/tmp/flathub" "$SCRATCH/calls"
}

# A Flathub that stalls costs time CI's job has little of (40 minutes, of
# which a run that builds Quickshell needs 30): five minutes for Flathub in
# all, on the test's clock, which every call timeout ends and every sleep
# moves on. Before, each call had two minutes and there were always three
# tries: seven minutes. A try that would have less than half a minute after
# its pause is not made: one began with a second left, which no fetch of
# Flathub's catalog takes.
@test "CI gives Flathub five minutes in all, however its calls stall" {
  local case part spent
  # Adding or fetching stalls; or adding takes 75 s and fetching stalls, so
  # that the second add uses up what is left and no fetch follows; or adding
  # takes 110 s, more than the 40 s left for the second; or adding takes
  # 119 s and fetching fails at once, so that the second try ends at 268 s.
  for case in remote-add=hangs update=hangs "remote-add=75 update=hangs" "remote-add=110 update=hangs" \
    "remote-add=119 update=fails"; do
    rm -f "$SCRATCH"/flatpak-*
    for part in $case; do echo "${part#*=}" >"$SCRATCH/flatpak-${part%%=*}"; done
    run_step ci.yml "The App Center's recipes"
    [ "$status" -eq 0 ] || { echo "$case: $output"; false; }
    [[ $output == *"::warning title=The App Center's recipes::Flathub's catalog could not be fetched"* ]]
    [ "$(grep '^check' "$SCRATCH/calls")" = "check " ]
    spent=$(($(cat "$SCRATCH/clock") - 1800000000))
    ((spent >= 240 && spent <= 300)) || { echo "$case: $spent s"; false; }
    # Every call has two minutes at most, and some time.
    fails grep -vxE 'timeout ([1-9][0-9]?|1[01][0-9]|120)' <(grep '^timeout' "$SCRATCH/calls")
    if [[ $case == "remote-add=75 update=hangs" ]]; then
      [ "$spent" -eq 300 ]
      [ "$(grep -c '^flatpak --user update ' "$SCRATCH/calls")" -eq 1 ]
    elif [[ $case == "remote-add=110 update=hangs" ]]; then
      grep -qx 'timeout 40' "$SCRATCH/calls"
    elif [[ $case == "remote-add=119 update=fails" ]]; then
      # A third try, after the pause, would have had 2 s.
      [ "$spent" -eq 268 ]
      [ "$(grep -c '^flatpak --user remote-add ' "$SCRATCH/calls")" -eq 2 ]
      [ "$(grep -c '^sleep 30$' "$SCRATCH/calls")" -eq 1 ]
    fi
  done
}
