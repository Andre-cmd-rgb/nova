#!/usr/bin/env bats

# nova-sessiond writes what happens too often for the journal at debug
# priority (a browser's wake lock, a few hundred times a day; each batch job
# stepped back), and its unit keeps none of it: 650 lines of one session
# were Chrome's video wake lock alone.

load ../test_helper

UNIT="$REPO_ROOT/src/session/systemd/nova-sessiond.service"

@test "nova-sessiond's unit keeps no line below info" {
  [ "$(sed -n 's/^LogLevelMax=//p' "$UNIT")" = info ]
}

