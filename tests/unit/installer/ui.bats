#!/usr/bin/env bats

load ../test_helper

setup() {
  setup_scratch
  # A screen of the test's own, whatever terminal runs it.
  export COLUMNS=80 LINES=50
  # shellcheck source=installer/ui.bash
  source "$REPO_ROOT/installer/ui.bash"
}

teardown() { teardown_scratch; }

plain() { sed $'s/\e\\[[0-9;]*m//g'; }

@test "centering: a multiline block keeps its own indentation at a wide width" {
  run ui_center 80 abcd ' xy'
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%38sabcd\n%38s xy' '' '')" ]
}

@test "centering: an odd number of spare columns leaves the extra one on the right" {
  run ui_center 11 abcd xy
  [ "$status" -eq 0 ]
  [ "$output" = $'   abcd\n   xy' ]
}

@test "centering: an oversized block keeps the old left margin" {
  run ui_center 3 abcd xy
  [ "$status" -eq 0 ]
  [ "$output" = $'  abcd\n  xy' ]
  [ "$(ui_left 4 4)" -eq 0 ]
}

@test "centering: block glyphs, wide characters and combining marks use display columns" {
  [ "$(LC_ALL=C ui_width '██')" -eq 2 ]
  [ "$(ui_width '界')" -eq 2 ]
  # A combining accent, as its UTF-8 bytes: bash turns $'\u0301' into
  # characters only in a UTF-8 locale, and a build container may have none.
  [ "$(ui_width $'e\xcc\x81')" -eq 1 ]
  run ui_center 8 '██' '界' $'e\xcc\x81'
  [ "$output" = $'   ██\n   界\n   e\xcc\x81' ]
}

@test "centering: terminal columns use a sane fallback without a tty" {
  [ "$(COLUMNS=101 ui_columns)" -eq 101 ]
  [ "$(COLUMNS=0 ui_columns)" -eq 80 ]
  [ "$(COLUMNS=-2 ui_columns)" -eq 80 ]
  [ "$(COLUMNS=invalid ui_columns)" -eq 80 ]
  [ "$(unset COLUMNS; ui_columns)" -eq 80 ]
}

@test "centering: the width is the terminal's, also for a list that comes on stdin" {
  # As ui_filter measures: the list on stdin, the answer captured, and no
  # COLUMNS, which a shell does not export to the scripts it runs. script(1)
  # gives it a terminal 200 columns wide.
  cat >"$SCRATCH/width" <<EOF
unset COLUMNS
stty cols 200 rows 50
source "$REPO_ROOT/installer/ui.bash"
cols=\$(echo list | ui_columns)
echo "\$cols"
EOF
  run script -qec "bash $SCRATCH/width" /dev/null
  [ "${output//$'\r'/}" = 200 ]
}

@test "header: the wordmark in the middle, as high on every screen of a size, then the line given" {
  ui_wordmark() { printf '  *\nNOVA\n'; }
  ui_header Setup 2>"$SCRATCH/header"
  plain <"$SCRATCH/header" >"$SCRATCH/plain"
  # A third of what the tallest screen leaves free of 50 rows: 5 above it.
  [ -z "$(sed -n 1,5p "$SCRATCH/plain" | tr -d '\n')" ]
  [ "$(sed -n 6p "$SCRATCH/plain")" = "$(printf '%38s  *' '')" ]
  [ "$(sed -n 7p "$SCRATCH/plain")" = "$(printf '%38sNOVA' '')" ]
  [ "$(sed -n 8p "$SCRATCH/plain")" = '' ]
  [ "$(sed -n 9p "$SCRATCH/plain")" = "$(printf '%37sSetup' '')" ]
  [ -z "$(sed -n 10,11p "$SCRATCH/plain" | tr -d '\n')" ]
  [ "$(wc -l <"$SCRATCH/plain")" = 11 ]
  # No line: the question starts two rows under the wordmark.
  ui_header 2>"$SCRATCH/header"
  [ "$(wc -l <"$SCRATCH/header")" = 9 ]
  # Nothing else: no steps, no rule.
  fails grep -q '[─√»]' "$SCRATCH/header"
  # A short screen has it on its second row.
  LINES=30 ui_header 2>"$SCRATCH/header"
  [ "$(plain <"$SCRATCH/header" | sed -n 2p)" = "$(printf '%38s  *' '')" ]
}

@test "header: the letters grey, the spark in the accent, as the welcome draws them" {
  ui_wordmark() { printf '    *\nNOVA\n'; }
  ui_mark 8 >"$SCRATCH/mark"
  [ "$(sed -n 1p "$SCRATCH/mark")" = $' \e[90m    \e[35m*\e[0m' ]
  [ "$(sed -n 2p "$SCRATCH/mark")" = $' \e[90mNOVA\e[35m\e[0m' ]
}

@test "header: a narrow or short console has the name for a wordmark, without wrapping" {
  COLUMNS=30
  ui_header Setup 2>"$SCRATCH/header"
  plain <"$SCRATCH/header" >"$SCRATCH/plain"
  [ "$(sed -n 6p "$SCRATCH/plain")" = "$(printf '%13snova' '')" ]
  [ "$(ui_width "$(cat "$SCRATCH/plain")")" -le 30 ]
  COLUMNS=200 LINES=25 ui_header Setup 2>"$SCRATCH/header"
  [ "$(plain <"$SCRATCH/header" | sed -n 2p)" = "$(printf '%98snova' '')" ]
}

@test "header: the released single file USB writer renders the same screen" {
  "$REPO_ROOT/tools/inline-ui" >"$SCRATCH/nova-usb"
  local cols
  for cols in 80 35; do
    COLUMNS=$cols ui_header Setup 2>"$SCRATCH/expected"
    COLUMNS=$cols bash -c 'source "$1"; ui_header Setup' _ "$SCRATCH/nova-usb" 2>"$SCRATCH/actual"
    cmp "$SCRATCH/expected" "$SCRATCH/actual"
  done
}

@test "notes: multiline paragraphs keep the column's margin and stdout stays free" {
  ui_note $'abcd\n xy' >"$SCRATCH/stdout" 2>"$SCRATCH/note"
  [ ! -s "$SCRATCH/stdout" ]
  [ "$(plain <"$SCRATCH/note")" = $'        abcd\n         xy' ]
}

@test "choices: in the column, whatever the labels' width" {
  stub_gum answer
  ui_choose Pick '' $'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789\tlong internal value ignored' >"$SCRATCH/answer"
  [ "$(cat "$SCRATCH/answer")" = answer ]
  grep -q -- '--padding 0 0 0 8 ' "$GUM_LOG"
  stub_gum two
  COLUMNS=200 ui_choose Pick '' $'One\t1' $'Two\t2' >"$SCRATCH/answer"
  grep -q -- '--padding 0 0 0 68 ' "$GUM_LOG"
  # No key help under it.
  grep -q -- '--no-show-help' "$GUM_LOG"
}

@test "choices: labels the same once cut are told apart, and the selection is the one named" {
  local base="Partition of a disk whose label goes on and on past the column's edge"
  gum() { printf '%s\n' "$@" >"$SCRATCH/args"; }
  COLUMNS=60 ui_choose Pick "$base two" "$base one"$'\t'1 "$base two"$'\t'2 "$base one"$'\t'3
  mapfile -t shown < <(sed -n '/^--$/,$p' "$SCRATCH/args" | tail -n +2)
  [ "${#shown[@]}" -eq 3 ]
  # Three labels, each different, each in the room beside the cursor; the values whole.
  [ "$(printf '%s\n' "${shown[@]}" | cut -f1 | sort -u | wc -l)" -eq 3 ]
  for line in "${shown[@]}"; do [ "$(ui_width "${line%%$'\t'*}")" -le 54 ]; done
  [ "$(printf '%s\n' "${shown[@]}" | cut -f2 | paste -sd' ')" = "1 2 3" ]
  [[ ${shown[1]%%$'\t'*} == *"... (2)" && ${shown[2]%%$'\t'*} == *"... (3)" ]]
  # The selection is the second's label, as shown.
  [ "$(grep -A1 -x -- --selected "$SCRATCH/args" | tail -n 1)" = "${shown[1]%%$'\t'*}" ]
}

@test "choices: an option that reads like a flag is an option" {
  gum() { printf '%s\n' "$@" >"$SCRATCH/args"; }
  ui_choose "Which network?" '' $'-x\t-x' $'--height=1\t--height=1'
  [ "$(sed -n '/^--$/,$p' "$SCRATCH/args" | paste -sd'|')" = $'--|-x\t-x|--height=1\t--height=1' ]
}

@test "widths: a wide character takes two columns, a mark none, a tab to the next stop" {
  [ "$(ui_width '本地磁盘')" -eq 8 ]
  [ "$(ui_width $'e\u0301te')" -eq 3 ]
  [ "$(ui_width $'a\tb')" -eq 9 ]
  [ "$(ui_width $'\e[1mbold\e[0m')" -eq 4 ]
  # Cut by columns: a label of wide characters keeps to the room beside the cursor.
  local cut
  cut=$(COLUMNS=24 ui_fit '本地磁盘本地磁盘本地磁盘本地磁盘')
  [ "$(ui_width "$cut")" -le 18 ]
  [[ $cut == *... ]]
  # A mark stays with its letter.
  [ "$(COLUMNS=18 ui_fit $'Caf\u00e9 Cafe\u0301 more')" = $'Caf\u00e9 Cafe\u0301...' ]
  # Wrapped by columns, and a tab as spaces.
  run ui_wrap 10 <<<$'本地磁盘本地 and words'
  [ "${lines[0]}" = '本地磁盘本' ]
  run ui_wrap 12 <<<$'ab\tcd ef gh'
  [ "${lines[0]}" = 'ab      cd' ]
}

@test "text: spaces at a break make no line of their own" {
  ui_wrap 7 <<<'abc def      ' >"$SCRATCH/wrapped"
  [ "$(cat "$SCRATCH/wrapped")" = 'abc def' ]
  [ "$(wc -l <"$SCRATCH/wrapped")" -eq 1 ]
}

@test "answers: a long one goes on under itself, in the column" {
  local line
  COLUMNS=40 ui_answered "Computer" "a-very-long-hostname-that-runs-on-and-on-up-to-63-characters-x" 2>"$SCRATCH/answer"
  plain <"$SCRATCH/answer" >"$SCRATCH/plain"
  [ "$(wc -l <"$SCRATCH/plain")" -gt 1 ]
  while IFS= read -r line; do [ "$(ui_width "$line")" -le 38 ]; done <"$SCRATCH/plain"
  [[ $(sed -n 1p "$SCRATCH/plain") == "  Computer      a-very"* ]]
  [[ $(sed -n 2p "$SCRATCH/plain") == "                "[a-z]* ]]
}

@test "choices: a label too wide for the column is cut to fit, the value and the selection whole" {
  local long="sdb  61.5 GB  SanDisk Extreme  ·  sdb1  57.3G  exfat  \"Ventoy\"  ·  sdb2  32M  vfat  \"VTOYEFI\""
  gum() { printf '%s\n' "$@" >"$SCRATCH/args"; }
  COLUMNS=80 ui_choose Pick "$long" "$long"$'\t'0 $'Short\t1' 'Bare and much too long for the column of a screen of eighty columns, so it is cut'
  # 64 less the cursor's two, the last three of them the dots.
  local cut="sdb  61.5 GB  SanDisk Extreme  ·  sdb1  57.3G  exfat  \"Vent..."
  [ "$(ui_width "$cut")" -eq 62 ]
  grep -qxF -- "$cut"$'\t'0 "$SCRATCH/args"
  grep -qxF -- $'Short\t1' "$SCRATCH/args"
  # A bare option prints itself, whole, whatever is shown.
  grep -qxF -- $'Bare and much too long for the column of a screen of eighty...\tBare and much too long for the column of a screen of eighty columns, so it is cut' "$SCRATCH/args"
  [ "$(grep -A1 -x -- --selected "$SCRATCH/args" | tail -n 1)" = "$cut" ]
}

@test "text: a paragraph wider than the column wraps inside it, keeping indentation and colours" {
  COLUMNS=30
  ui_note 'Nova installs over the network, so it needs a connection first.' 2>"$SCRATCH/note"
  [ "$(plain <"$SCRATCH/note")" = $'  Nova installs over the\n  network, so it needs a\n  connection first.' ]
  # Every line in the colour.
  [ "$(grep -c $'^  \e\\[90m' "$SCRATCH/note")" -eq 3 ]
  ui_note '  ( 33/412) installing package-33 at last' 2>"$SCRATCH/note"
  [ "$(plain <"$SCRATCH/note")" = $'    ( 33/412) installing\n    package-33 at last' ]
  # A word longer than the column is cut; bold goes on onto the next line.
  ui_title "/var/log/nova-install.log.1.and.more" 2>"$SCRATCH/note"
  [ "$(plain <"$SCRATCH/note")" = $'  /var/log/nova-install.log.\n  1.and.more' ]
  grep -q $'^  \e\\[97m\e\\[1m1.and.more' "$SCRATCH/note"
  # A question goes over lines, as gum shows its header.
  [ "$(ui_question 'No network. Plug in an Ethernet cable, then Yes.')" = $'No network. Plug in an\nEthernet cable, then Yes.' ]
}

# The rule the screens keep, at any width: everything is in the column, from
# its left edge to its right one: the wordmark, text, answers, warnings, the
# summary, and gum's prompts, fields and lists, which are given the column's
# margin and the room left in it.
@test "layout: at every width, everything keeps to the column" {
  local cols width margin line left right n=0 call
  gum() { printf '%s\0' "$@" >"$(mktemp "$SCRATCH/gum.XXXXXX")"; }
  for cols in 40 60 80 84 100 120 160 240; do
    COLUMNS=$cols LINES=50
    width=$(ui_frame_width) margin=$(ui_margin)
    [ "$((margin * 2 + width))" -ge $((cols - 1)) ]
    [ "$((margin * 2 + width))" -le "$cols" ]
    {
      ui_header Setup
      ui_note "Chrome is offered at your first login online, and the rest of what the network brings with it later."
      ui_answered Name "Ada Lovelace"
      ui_box $'\e[33mErase        \e[97mnvme0n1  1.0 TB  WD_BLACK SN850X 1000GB with a model name that is long' \
        "             nvme0n1p3  952.6G  ntfs  \"Windows\"" "" "$(ui_bar 1 4 34)  3.6 GB of 61.5 GB"
      ui_warn "That is a big disk for a stick. Make sure it is not a backup drive before it is erased."
      ui_error "nova-install: the install stopped at install-packages.bash:123 (pacstrap -K /mnt base), in the step Packages, in all."
    } 2>"$SCRATCH/screen"
    plain <"$SCRATCH/screen" >"$SCRATCH/plain"
    n=0
    while IFS= read -r line; do
      n=$((n + 1))
      [ -n "${line// /}" ] || continue
      left=${line%%[! ]*}
      right=$(ui_width "$line")
      [ "${#left}" -ge "$margin" ] || { echo "$cols columns, line $n starts at ${#left}: $line"; return 1; }
      [ "$right" -le $((margin + width)) ] || { echo "$cols columns, line $n ends at $right: $line"; return 1; }
    done <"$SCRATCH/plain"

    rm -f "$SCRATCH"/gum.*
    ui_input "Your name" "Ada" >/dev/null
    ui_secret "Passphrase" >/dev/null
    printf 'UTC\n' | ui_filter "Time zone" >/dev/null
    ui_choose "Which disk? Everything on it will be erased." '' "$(printf 'd%.0s' {1..300})"$'\t'0 >/dev/null
    ui_confirm "No network found. Plug in a cable and choose Yes, or choose No to go on without one." >/dev/null
    [ "$(ls "$SCRATCH"/gum.* | wc -l)" -eq 5 ]
    for call in "$SCRATCH"/gum.*; do
      mapfile -d '' -t args <"$call"
      local i kind=${args[0]} cursor=2
      # No key help under any of them.
      [[ " ${args[*]} " == *" --no-show-help "* ]]
      for i in "${!args[@]}"; do
        case ${args[i]} in
          --padding) [ "${args[i + 1]}" = "0 0 0 $margin" ] ;;
          # The text's width, with the "» " before it and the cursor after.
          --width) [ $((args[i + 1] + 3)) -eq "$width" ] ;;
          --header) while IFS= read -r line; do [ "$(ui_width "$line")" -le "$width" ]; done <<<"${args[i + 1]}" ;;
          # An option, cut to the room beside the cursor (not the delimiter).
          ?*$'\t'*) [ "$(ui_width "${args[i]%%$'\t'*}")" -eq $((width - cursor)) ] ;;
        esac
      done
      # gum confirm's question is its last argument.
      if [[ $kind == confirm ]]; then
        while IFS= read -r line; do [ "$(ui_width "$line")" -le "$width" ]; done <<<"${args[-1]}"
      fi
    done
  done
}

@test "input and secret: fields as wide as the column, answers on stdout" {
  stub_gum Ada secret
  [ "$(ui_input Name '' 'Your name')" = Ada ]
  [ "$(ui_secret Password)" = secret ]
  # The column less the "» " before the text and the cursor after: 64 - 3.
  [ "$(grep -c -- '--width 61 --padding 0 0 0 8 ' "$GUM_LOG")" -eq 2 ]
  grep -q -- '^input --password' "$GUM_LOG"
  COLUMNS=25
  [ "$(ui_field_width Name '' 'Your name')" -eq 18 ]
  COLUMNS=1
  [ "$(ui_field_width Name '' '')" -eq 1 ]
}

@test "answers: they line up with each other, and the next question has a line above it" {
  stub_gum Ada engine
  ui_answered Name Ada 2>"$SCRATCH/answers"
  ui_answered Username ada 2>>"$SCRATCH/answers"
  [ "$(plain <"$SCRATCH/answers")" = $'        Name          Ada\n        Username      ada' ]
  ui_input Password >/dev/null
  [ "$(sed -n 1p "$GUM_LOG")" = 'input --header ' ]
  [[ $(sed -n 2p "$GUM_LOG") == 'Password --prompt'* ]]
  # Text in between sits right above the question again.
  ui_warn 'Too short.' 2>/dev/null
  ui_input Password >/dev/null
  [[ $(sed -n 3p "$GUM_LOG") == 'input --header Password --prompt'* ]]
}

@test "filter: the list stays on its stdin, the answer on stdout" {
  stub_gum Europe/Rome
  printf 'UTC\nEurope/Rome\n' | ui_filter 'Time zone' >"$SCRATCH/answer"
  [ "$(cat "$SCRATCH/answer")" = Europe/Rome ]
  [ "$(cat "$GUM_LOG.filter")" = $'UTC\nEurope/Rome' ]
  grep -q -- '--width 61 --padding 0 0 0 8 ' "$GUM_LOG"
}

@test "box: no frame, the lines at the column's edge, colours kept" {
  ui_box abcd $'\e[33mxy\e[0m' '' efg 2>"$SCRATCH/box"
  [ "$(plain <"$SCRATCH/box")" = $'        abcd\n        xy\n\n        efg' ]
  grep -q $'\e\\[33mxy' "$SCRATCH/box"
  fails grep -q '[┌│└─]' "$SCRATCH/box"
}

@test "box: a line too long for the column goes on under itself, past its label, in its colours" {
  ui_box $'\e[90mLayout       \e[37m2 GiB EFI partition, btrfs with snapshots, 31 GiB swap file' \
    'Time zone    Europe/Rome' 2>"$SCRATCH/box"
  plain <"$SCRATCH/box" >"$SCRATCH/plain"
  [ "$(sed -n 1p "$SCRATCH/plain")" = "        Layout       2 GiB EFI partition, btrfs with snapshots, 31 GiB" ]
  [ "$(sed -n 2p "$SCRATCH/plain")" = "                     swap file" ]
  [ "$(sed -n 3p "$SCRATCH/plain")" = "        Time zone    Europe/Rome" ]
  # The next line starts in the value's colour, not the label's.
  grep -q $'             \e\\[90m\e\\[37mswap file' "$SCRATCH/box"
}

@test "bar: thin, the part used in the accent on the track, clamped to the whole" {
  [ "$(ui_bar 1 4 8 | plain)" = '▄▄▄▄▄▄▄▄' ]
  [ "$(ui_bar 1 4 8)" = $'\e[35m▄▄\e[90m▄▄▄▄▄▄\e[0m' ]
  [ "$(ui_bar 9 4 4)" = $'\e[35m▄▄▄▄\e[90m\e[0m' ]
  [ "$(ui_bar 0 0 3)" = $'\e[35m\e[90m▄▄▄\e[0m' ]
  # On the console the track has a slot of its own, a shade off the page.
  UI_TRACK=4
  [ "$(ui_bar 1 2 2)" = $'\e[35m▄\e[34m▄\e[0m' ]
}

@test "console font: about 45 rows and 100 columns, on any screen" {
  [ "$(ui_console_font_for 1920 1080)" = ter-i24n ]
  [ "$(ui_console_font_for 3840 2160)" = 'ter-i24n -d' ]
  [ "$(ui_console_font_for 3840 2400)" = 'ter-i24n -d' ]
  [ "$(ui_console_font_for 2560 1600)" = ter-i32n ]
  [ "$(ui_console_font_for 1366 768)" = ter-i16n ]
  [ "$(ui_console_font_for 1280 800)" = ter-i16n ]
  [ "$(ui_console_font_for 800 600)" = ter-i12n ]
  [ "$(ui_console_font_for 640 480)" = ter-i12n ]
}

@test "console: never in a terminal, and once for the installer and what it starts" {
  TERM=xterm-256color ui_console_begin 2>"$SCRATCH/out"
  [ ! -s "$SCRATCH/out" ]
  [ -z "${NOVA_CONSOLE:-}" ]
  ui_console_tty() { echo /dev/tty1; }
  NOVA_CONSOLE=1 ui_console_begin 2>"$SCRATCH/out"
  [ ! -s "$SCRATCH/out" ]
}

@test "console: the default theme's colours and a font for the screen, and the kernel's colours back" {
  ui_console_tty() { echo /dev/tty1; }
  mkdir -p "$SCRATCH/fb" "$SCRATCH/fonts" "$SCRATCH/bin"
  echo 3840,2160 >"$SCRATCH/fb/virtual_size"
  touch "$SCRATCH/fonts/ter-i24n.psf.gz"
  UI_FB=$SCRATCH/fb UI_FONTS=$SCRATCH/fonts UI_COLORS=$SCRATCH/none
  # A kernel that takes no doubled font gets the largest plain one.
  printf '#!/bin/bash\necho "$*" >>"%s/setfont.log"\n[[ $* != *-d ]]\n' "$SCRATCH" >"$SCRATCH/bin/setfont"
  chmod +x "$SCRATCH/bin/setfont"
  PATH=$SCRATCH/bin:$PATH ui_console_begin 2>"$SCRATCH/out"
  [ "$(cat "$SCRATCH/setfont.log")" = $'-C /dev/tty1 ter-i24n -d\n-C /dev/tty1 ter-i32n' ]
  # Without the stick's copy, white's: the page, the accent, the ink; the
  # text a little softer; the grey of the wordmark's letters, the ink at 57%;
  # the track, at 12%.
  grep -qF $'\e]P0ffffff' "$SCRATCH/out"
  grep -qF $'\e]P5575757' "$SCRATCH/out"
  grep -qF $'\e]Pf121212' "$SCRATCH/out"
  grep -qF $'\e]P7363636' "$SCRATCH/out"
  grep -qF $'\e]P8787878' "$SCRATCH/out"
  grep -qF $'\e]P4e3e3e3' "$SCRATCH/out"
  [ "$NOVA_CONSOLE" = "$$" ]
  [ "$NOVA_CONSOLE_SIZE" = 3840,2160 ]
  [ "$UI_TRACK" = 4 ]
  ui_console_end 2>"$SCRATCH/out"
  [ "$(cat "$SCRATCH/out")" = $'\e[0m\e]R' ]
  [ -z "${NOVA_CONSOLE:-}" ]
  # Only the program that set them gives them back.
  NOVA_CONSOLE=1 ui_console_end 2>"$SCRATCH/out"
  [ ! -s "$SCRATCH/out" ]
}

@test "console: a theme's colours.toml, read for the page, the ink, the accent and the rest" {
  UI_COLORS=$REPO_ROOT/theme/palettes/catppuccin/colors.toml
  ui_palette
  [ "${#UI_PALETTE[@]}" -eq 16 ]
  [ "${UI_PALETTE[0]}" = 1e1e2e ]
  [ "${UI_PALETTE[15]}" = cdd6f4 ]
  [ "${UI_PALETTE[5]}" = cba6f7 ]
  [ "${UI_PALETTE[1]}" = f38ba8 ]
  [ "${UI_PALETTE[8]}" = "$(ui_mix cdd6f4 1e1e2e 57)" ]
}

# White's red and yellow are greys, which an erased disk's warning and a failed
# bar would not stand out in.
@test "console: warnings and errors stand out from the text, in white's theme and in a dark one" {
  local theme
  for theme in white catppuccin; do
    UI_COLORS=$REPO_ROOT/theme/palettes/$theme/colors.toml
    ui_palette
    [ "${UI_PALETTE[UI_WARN]}" != "${UI_PALETTE[UI_TEXT]}" ]
    [ "${UI_PALETTE[UI_ERROR]}" != "${UI_PALETTE[UI_TEXT]}" ]
    [ "${UI_PALETTE[UI_WARN]}" != "${UI_PALETTE[UI_ERROR]}" ]
    [ "$(ui_chroma "${UI_PALETTE[UI_WARN]}")" -ge 48 ]
    [ "$(ui_chroma "${UI_PALETTE[UI_ERROR]}")" -ge 48 ]
  done
  # On white, dark enough to read.
  UI_COLORS=$REPO_ROOT/theme/palettes/white/colors.toml
  ui_palette
  [ "$(ui_luma "${UI_PALETTE[UI_WARN]}")" -lt 128 ]
  [ "$(ui_luma "${UI_PALETTE[UI_ERROR]}")" -lt 128 ]
  # A theme's own red stays its own.
  UI_COLORS=$REPO_ROOT/theme/palettes/catppuccin/colors.toml
  ui_palette
  [ "${UI_PALETTE[UI_ERROR]}" = f38ba8 ]
}

# tools/build-iso puts the colours of the theme a new account starts in beside
# ui.bash on the stick, from the name create_user sets; build-iso runs only in
# CI, as root, so its way to the name is checked here.
@test "console: the stick's colours are the theme a new account starts in" {
  local theme='' root=$REPO_ROOT
  # build-iso's own lines, run here.
  [ "$(grep -c '^theme=' "$REPO_ROOT/tools/build-iso")" -eq 2 ]
  eval "$(grep '^theme=' "$REPO_ROOT/tools/build-iso")"
  [ -n "$theme" ]
  grep -q "nova-theme set $theme\b" "$REPO_ROOT/installer/setup.bash"
  [ -r "$REPO_ROOT/theme/palettes/$theme/colors.toml" ]
  grep -qF 'install -Dm644 "$root/theme/palettes/$theme/colors.toml" "$share/colors.toml"' "$REPO_ROOT/tools/build-iso"
}

# A graphics driver that takes the console over from the firmware's gives it
# another size: the font is picked again for it, once.
@test "console: a screen of another size than its font was picked for gets the font for its size" {
  ui_console_tty() { echo /dev/tty1; }
  mkdir -p "$SCRATCH/fb" "$SCRATCH/fonts" "$SCRATCH/bin"
  touch "$SCRATCH/fonts/ter-i24n.psf.gz" "$SCRATCH/fonts/ter-i16n.psf.gz"
  UI_FB=$SCRATCH/fb UI_FONTS=$SCRATCH/fonts
  printf '#!/bin/bash\necho "$*" >>"%s/setfont.log"\n' "$SCRATCH" >"$SCRATCH/bin/setfont"
  chmod +x "$SCRATCH/bin/setfont"
  echo 1920,1080 >"$SCRATCH/fb/virtual_size"
  # Not on the console: nothing.
  NOVA_CONSOLE='' NOVA_CONSOLE_SIZE=1280,800 PATH=$SCRATCH/bin:$PATH ui_console_refit
  [ ! -e "$SCRATCH/setfont.log" ]
  # The size it was picked for: nothing.
  NOVA_CONSOLE=1 NOVA_CONSOLE_SIZE=1920,1080 PATH=$SCRATCH/bin:$PATH ui_console_refit
  [ ! -e "$SCRATCH/setfont.log" ]
  NOVA_CONSOLE=1 NOVA_CONSOLE_SIZE=1280,800
  PATH=$SCRATCH/bin:$PATH ui_console_refit
  [ "$(cat "$SCRATCH/setfont.log")" = '-C /dev/tty1 ter-i24n' ]
  [ "$NOVA_CONSOLE_SIZE" = 1920,1080 ]
  # And every screen asks.
  echo 1280,800 >"$SCRATCH/fb/virtual_size"
  PATH=$SCRATCH/bin:$PATH ui_header 2>/dev/null
  [ "$(tail -n 1 "$SCRATCH/setfont.log")" = '-C /dev/tty1 ter-i16n' ]
}

@test "prompts: Esc returns, No stays false and Ctrl+C stops through ui_ask" {
  stub_gum '!1' '!1' '!130'
  run ui_input Name
  [ "$status" -eq 1 ]
  run ui_confirm Continue? no
  [ "$status" -eq 1 ]
  grep -q -- '--default=false' "$GUM_LOG"
  run ui_ask ui_choose Pick '' $'One\t1'
  [ "$status" -eq 130 ]
  [[ $output == *Stopped.* ]]
}
