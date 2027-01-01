#!/bin/sh
# mpv in Nova's session: the graphics card decodes a film where it can, and not
# the processor, which is mpv's own choice and costs battery; and a song without
# a picture shows what it is, not a black window. Installed as mpv among Nova's
# commands, which come first on the session's PATH.
# Somebody's own settings hold, and so does what the command says: of two
# options mpv takes the later.
home=${XDG_CONFIG_HOME:-$HOME/.config}/mpv
own() { grep -qsE "^[[:space:]]*(no-)?($1)" "${MPV_HOME:-$home}/mpv.conf" "$HOME/.mpv/mpv.conf" /etc/mpv/mpv.conf; }
own 'osc|osd|script-opt' || set -- --include="${NOVA_PATH:-/usr/share/nova}/mpv/song.conf" "$@"
own hwdec || set -- --hwdec=auto "$@"
exec /usr/bin/mpv "$@"
