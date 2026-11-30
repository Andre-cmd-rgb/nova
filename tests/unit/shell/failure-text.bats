#!/usr/bin/env bats

# A command's error, shown in the shell, is said one way: Util.failureText
# takes its last line, takes off the program's name that every error of
# Nova's begins with (nova-dns: ...), and makes it a sentence, or gives the
# view's own words where it said nothing. A view that showed a helper's
# stderr as it came said "nova-power-gpu: this computer has no switchable
# discrete GPU" on Settings' banner. failure-text.awk finds a stderr read any
# other way.

load ../test_helper

shell=$REPO_ROOT/src/shell

check() { # folder
  local file
  cd "$1" || return
  while IFS= read -r -d '' file; do
    awk -f "$BATS_TEST_DIRNAME/failure-text.awk" "$file" "$file"
  done < <(find . -name '*.qml' -print0 | LC_ALL=C sort -z) | sed 's#^\./##'
}

@test "every command's stderr the shell reads goes through Util.failureText" {
  run check "$shell"
  [ "$status" -eq 0 ]
  [ -z "$output" ] || { echo "$output"; false; }
  # The check reads something: the views that show a helper's error.
  [ "$(grep -rlE 'stderr:[[:space:]]*StdioCollector' --include='*.qml' "$shell" | wc -l)" -ge 8 ]
}

@test "the check finds a stderr read raw, or by the collector itself, and passes failureText's, on its line or the next" {
  setup_scratch
  mkdir -p "$SCRATCH/shell"
  cat >"$SCRATCH/shell/Raw.qml" <<'EOF'
Process {
  stderr: StdioCollector {
    id: errors
    waitForEnd: true
  }
  onExited: root.failure = errors.text.trim() || "Could not."
}
EOF
  cat >"$SCRATCH/shell/Itself.qml" <<'EOF'
Process {
  stderr: StdioCollector {
    onStreamFinished: root.said = text
  }
}
EOF
  cat >"$SCRATCH/shell/Changed.qml" <<'EOF'
Process {
  stderr: StdioCollector {
    id: errors
    onTextChanged: root.said = text
  }
}
EOF
  cat >"$SCRATCH/shell/Inline.qml" <<'EOF'
Process {
  stderr: StdioCollector { id: said; waitForEnd: true }
  onExited: root.failure = Util.failureText(said.text, "Could not.") + said.text
}
EOF
  cat >"$SCRATCH/shell/Kept.qml" <<'EOF'
Process {
  // errors.text is read below, as it should be.
  stderr: StdioCollector {
    id: errors
    waitForEnd: true
  }
  stdout: StdioCollector { id: out }
  onExited: {
    root.failure = Util.failureText(errors.text, "Could not.")
    root.other = Commons.Util.failureText( errors.text, "")
    root.read(out.text, myerrors.text)
    root.broken = Util.failureText(
      errors.text, "Could not.")
  }
}
EOF
  cat >"$SCRATCH/shell/Quiet.qml" <<'EOF'
Process {
  stderr: StdioCollector {}
}
EOF
  run check "$SCRATCH/shell"
  teardown_scratch
  [ "$status" -eq 0 ]
  [ "$output" = "Changed.qml:4: a stderr collector reads its own text: give it an id and hand its text to Util.failureText
Inline.qml:3: said.text read other than as Util.failureText's first argument
Itself.qml:3: a stderr collector reads its own text: give it an id and hand its text to Util.failureText
Raw.qml:6: errors.text read other than as Util.failureText's first argument" ]
}
