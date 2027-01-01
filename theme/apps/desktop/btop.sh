#!/bin/sh
# btop in Nova's colours, in Nova's session: installed as btop among Nova's
# commands, which come first on the session's PATH.
look=${XDG_STATE_HOME:-$HOME/.local/state}/nova/look/btop
[ -f "$look/btop.conf" ] || exec /usr/bin/btop "$@"
exec /usr/bin/btop --config "$look/btop.conf" --themes-dir "$look/themes" "$@"
