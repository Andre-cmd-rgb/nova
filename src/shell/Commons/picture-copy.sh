#!/bin/bash
# picture-copy.sh: what the shell's scripts that take a picture another
# program names share, sourced (files.sh copies a notification's pictures
# with it; the clipboard's capture.sh and prune-images.sh check an image
# with picture_type):
#
#   copy <from> <to> [<px>]      <from> copied to <to> as a picture the shell
#                                may load, for a room <px> a side if given;
#                                1 when it gets no copy
#   picture_type <file>          the kind of picture <file> is by its first
#                                bytes, on a line; 1 for one that may name
#                                another file
#
# The copy is nova-picture-copy's (src/shell/pictures, on PATH from
# /usr/lib/nova/bin), as every copy Commons/Pictures.qml loads is: a regular
# file alone, opened without waiting on it, 5 MiB at most within 1 s, kept
# as it is when its first bytes are a picture's that names no other file
# (the kinds picture_type says), else drawn as a PNG by librsvg in Nova's
# sandbox; for a room, one its header says is past twice the room a side
# drawn no larger by vips in the sandbox, and one past 16384 by 16384
# refused. Run as a command, this hands its jobs to nova-picture-copy.

copy() { [[ $(nova-picture-copy ${3:+room "$3"} file "$1" "$2") == ok ]]; }

# The kind of picture the file <1> is by its first bytes, on a line: png,
# jpeg, gif, webp, bmp, tiff or xpm, pictures that name no other file; 1 for
# any other. nova-picture-copy's header.rs tells them the same way.
picture_type() {
  local start
  start=$(head -c 12 -- "$1" 2>/dev/null | od -An -tx1 | tr -d ' \n')
  case $start in
    89504e470d0a1a0a*) echo png ;;
    ffd8ff*) echo jpeg ;;
    474946383[79]61*) echo gif ;;
    52494646????????57454250) echo webp ;;
    424d*) echo bmp ;;
    49492a00* | 4d4d002a*) echo tiff ;;
    2f2a2058504d202a2f*) echo xpm ;;
    *) return 1 ;;
  esac
}

[[ ${BASH_SOURCE[0]} == "$0" ]] || return 0
exec nova-picture-copy "$@"
