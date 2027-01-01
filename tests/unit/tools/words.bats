#!/usr/bin/env bats

# Nova's texts speak with one voice: ARCHITECTURE.md, "The words".

load ../test_helper

setup() { setup_scratch; }
teardown() { teardown_scratch; }

@test "texts are in sentence case, in American spelling, and without jargon or contractions" {
  cd "$REPO_ROOT"
  run python3 "$BATS_TEST_DIRNAME/words.py"
  printf '%s\n' "$output"
  [ "$status" -eq 0 ]
}

@test "a text written another way is found, and a name or a new sentence is not" {
  cat >"$SCRATCH/View.qml" <<'QML'
    // "Add Pictures" in a comment
    text: "Add Pictures"
    text: "The printer can’t be reached"
    label: "The accent colour"
    detail: "Restarted successfully"
    text: "Open the App Center. Get it there: Nova has one"
    label: "Do Not Disturb"
    icon: "Not Shown"
    password.failure = "Too Many Tries"
    {"label": "The accent", "aliases": ["highlight colour"]}
    text: "Welcome to Nova 2"
    text: "Nova 2.1.0 is ready"
QML
  run python3 "$BATS_TEST_DIRNAME/words.py" "$SCRATCH/View.qml"
  [ "$status" -eq 1 ]
  [ "$(cut -d: -f2,3 <<<"$output")" = "2: capitals
3: curly apostrophe
3: contraction
4: word
5: word
9: capitals
11: word" ]
  printf '%s\n' "folder=\$(nova-file-picker --title 'Add a Folder' --directory)" '  "It is not whole." --button "Finish It" --exec true' >"$SCRATCH/folders.sh"
  run python3 "$BATS_TEST_DIRNAME/words.py" "$SCRATCH/folders.sh"
  [ "$status" -eq 1 ]
  [ "${#lines[@]}" -eq 2 ]
}
