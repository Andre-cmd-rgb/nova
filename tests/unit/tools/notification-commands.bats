#!/usr/bin/env bats

# Any program on the session bus may send a notification's hints, a sandboxed
# app's too, so no hint carries a command: a file in Nova's runtime folder
# does, which the nova-command hint names.

load ../test_helper

@test "the commands' files are written in one place, and read in one" {
  # Code only: no README, and no line that is a comment.
  run bash -c "git -C '$REPO_ROOT' grep -n nova-command -- src ':(exclude)*.md' | grep -vE '^[^:]+:[0-9]+:[[:space:]]*(#|//)' | cut -d: -f1 | sort -u"
  [ "$output" = $'src/cli/bin/nova-notification-send\nsrc/shell/plugins/notifications/Notes.js' ]
}
