#!/usr/bin/env bats

# tools/doc-paths-check (make check-doc-paths, in make lint, and CI's docs
# job): a file or folder of the repository's that the docs name in
# backticks is there. Docs once named the shell's Commons/picture-copy.sh
# before the change that brought it had landed. Run in a scratch repository
# of the test's own, with files of its own.

load ../test_helper

setup() {
  setup_scratch
  repo=$SCRATCH/repo
  mkdir -p "$repo/tools" "$repo/src/shell/Commons" "$repo/src/shell/plugins/lock" "$repo/packaging/qt6-svg" "$repo/docs/hardware" "$repo/docs/release-notes"
  git -C "$repo" init -q
  touch "$repo/tools/release-next" "$repo/src/shell/Commons/picture-copy.sh" "$repo/src/shell/plugins/lock/LockView.qml" \
    "$repo/packaging/qt6-svg/PKGBUILD" "$repo/docs/other.md"
  git -C "$repo" add .
}

teardown() { teardown_scratch; }

check() { (cd "$repo" && "$REPO_ROOT/tools/doc-paths-check" "$@"); }

@test "a path of the repository's that is not there fails, by its file and line; one that is there passes" {
  cat >"$repo/docs/page.md" <<'EOF'
`tools/release-next --minor` and `tools/release-last`.
The shell's `Commons/picture-copy.sh`, `Commons/picture-move.sh`, `plugins/lock/LockView.qml:12`.
`src/shell/Commons/picture-copy.sh`, `packaging/qt6-svg/` and `packaging/qt6-svg/UPSTREAM.md`, [a link](other.md), `docs/other.md#a-heading`.
`packaging/qt6-base`
A folder gone, with what was in it: `packaging/gone/PKGBUILD`, `tools/gone/step.sh`.
EOF
  run check docs/page.md
  [ "$status" -eq 1 ]
  [ "$output" = "docs/page.md:1: tools/release-last
docs/page.md:2: Commons/picture-move.sh
docs/page.md:3: packaging/qt6-svg/UPSTREAM.md
docs/page.md:4: packaging/qt6-base
docs/page.md:5: packaging/gone/PKGBUILD
docs/page.md:5: tools/gone/step.sh" ]
  git -C "$repo" add docs/page.md
  touch "$repo/tools/release-last" "$repo/src/shell/Commons/picture-move.sh" "$repo/packaging/qt6-svg/UPSTREAM.md"
  # Tracked, not only there: the docs describe the repository.
  run check docs/page.md
  [ "$status" -eq 1 ]
  git -C "$repo" add .
  mkdir "$repo/packaging/qt6-base"
  touch "$repo/packaging/qt6-base/PKGBUILD"
  sed -i '$d' "$repo/docs/page.md"
  git -C "$repo" add packaging/qt6-base
  run check docs/page.md
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "placeholders, patterns, paths outside the repository and another project's files are left alone" {
  cat >"$repo/docs/page.md" <<'EOF'
`packaging/<name>/PKGBUILD`, `tools/*`, `docs/release-notes/<version>.md`, `src/shell/…/x.qml`, `tools/{a,b}`, `$HOME/tools/x`.
`/usr/lib/qt6/x`, `~/.config/nova/x`, `https://example.com/tools/x`, `../tools/x`, `etc/pacman.d/x`, `nova update`, `tools`.
Hyprland's `src/render/pass/Pass.cpp`, `src/Compositor.cpp` and `tests/desktop/view/X11EmulatedMode.cpp`; Quickshell's `src/io/process.cpp`; the built `plugins/index.json`.
EOF
  run check docs/page.md
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "with no files, it reads the docs under docs/ but the release notes; no docs at all is an error" {
  echo 'Named: `tools/gone`.' >"$repo/docs/release-notes/1.0.0.md"
  echo 'Named: `tools/gone`.' >"$repo/docs/hardware/laptop.md"
  echo 'Named: `tools/gone`.' >"$repo/README.md"
  git -C "$repo" add .
  run check
  [ "$status" -eq 1 ]
  [ "$output" = "docs/hardware/laptop.md:1: tools/gone" ]
  git -C "$repo" rm -q --cached -r docs
  run check
  [ "$status" -eq 2 ]
  [ "$output" = "doc-paths-check: no docs under docs/" ]
}

@test "it runs in a git repository, and takes no options" {
  run bash -c "cd '$SCRATCH' && '$REPO_ROOT/tools/doc-paths-check'"
  [ "$status" -eq 2 ]
  [ "$output" = "doc-paths-check: not in a git repository" ]
  run check --all
  [ "$status" -eq 2 ]
  [[ $output == "doc-paths-check: every file or folder of the repository"* ]]
}
