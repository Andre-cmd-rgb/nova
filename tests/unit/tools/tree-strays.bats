#!/usr/bin/env bats

# Nothing a command leaves behind is committed. On 12-05 three empty files,
# `.1`, `.2` and `.3`, the output of a test's sed run before its folder was
# set, went in with a commit and sat at the top of the tree on GitHub. The
# top of the tree holds only what is listed here, and a file with nothing in
# it is one of the few that mean to be empty.
load ../test_helper

setup() {
  git -C "$REPO_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1 || needs "a tree git can read"
}

# What the top of the tree holds, files and folders, tracked or new.
TOP=(
  .gitattributes .github .gitignore Cargo.lock Cargo.toml LICENSE Makefile
  NOTICE README.md data docs installer packaging site src tests theme tools
)

# The files meant to be empty: a marker the first login reads, the
# keyring's list of revoked keys, empty until one is, and Nova Ad Block's
# empty text a blocked request is answered with (`$redirect=noop.txt`).
EMPTY=(
  data/skel/.local/state/nova/welcome-pending
  packaging/nova-keyring/nova-revoked
  src/adblock/extension/stand-ins/noop.txt
)

files() { # repo
  { git -C "$1" ls-files -z; git -C "$1" ls-files -z --others --exclude-standard; } | tr '\0' '\n'
}

# What is at the top of <repo> and not listed.
strays_at_top() { # repo
  files "$1" | cut -d/ -f1 | LC_ALL=C sort -u | grep -vxF -f <(printf '%s\n' "${TOP[@]}") || true
}

# The files of <repo> with nothing in them that are not meant to be empty.
empty_files() { # repo
  local path
  while IFS= read -r path; do
    [[ -f $1/$path && ! -L $1/$path && ! -s $1/$path ]] || continue
    printf '%s\n' "${EMPTY[@]}" | grep -qxF -- "$path" || printf '%s\n' "$path"
  done < <(files "$1")
}

@test "the top of the tree holds only what is listed" {
  run strays_at_top "$REPO_ROOT"
  [ -z "$output" ] || { echo "not listed at the top of the tree: $output"; false; }
}

@test "no file is empty but those meant to be" {
  run empty_files "$REPO_ROOT"
  [ -z "$output" ] || { echo "empty, and not meant to be: $output"; false; }
}

@test "the checks find a stray at the top and an empty file anywhere, and pass the listed ones" {
  local repo=$BATS_TEST_TMPDIR/repo
  git init -q "$repo"
  mkdir -p "$repo/src" "$repo/packaging/nova-keyring"
  : >"$repo/.1"
  echo x >"$repo/README.md"
  : >"$repo/src/out"
  : >"$repo/packaging/nova-keyring/nova-revoked"
  run strays_at_top "$repo"
  [ "$output" = ".1" ]
  run empty_files "$repo"
  [ "$output" = "$(printf '%s\n' .1 src/out)" ]
}
