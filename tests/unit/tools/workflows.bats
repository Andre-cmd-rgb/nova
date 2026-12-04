#!/usr/bin/env bats

# The workflows run nothing a moved tag could change: the release's jobs hold
# Nova's signing key, and each action and container image they use is pinned
# to what it was when it was read (an action to a commit, an image to its
# digest, tools/pin-images). And git, as root in a container, runs on a
# checkout it was told is safe.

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
