#!/usr/bin/env bats

# theme/cursor/build: Nova's cursor theme, made once for the file, and made
# from sources with a mistake in them.

load ../test_helper

needs_tools() {
  local tool
  for tool in rsvg-convert xcursorgen hyprcursor-util bsdtar; do
    command -v "$tool" >/dev/null || needs "$tool"
  done
}

setup_file() {
  command -v rsvg-convert >/dev/null && command -v xcursorgen >/dev/null &&
    command -v hyprcursor-util >/dev/null || return 0
  "$REPO_ROOT/theme/cursor/build" "$BATS_FILE_TMPDIR/Nova" >"$BATS_FILE_TMPDIR/build.log" 2>&1 ||
    echo $? >"$BATS_FILE_TMPDIR/failed"
}

setup() {
  needs_tools
  setup_scratch
  THEME=$BATS_FILE_TMPDIR/Nova
}

teardown() { teardown_scratch; }

images() {
  source <(sed -n '/^images() {/,/^}/p' "$REPO_ROOT/theme/cursor/build")
  images "$@"
}

# A copy of theme/cursor with only the designs given and their names.
sources() { # design...
  local design
  mkdir -p "$SCRATCH/cursor/src"
  cp -r "$REPO_ROOT/theme/cursor/build" "$REPO_ROOT/theme/cursor/style" "$REPO_ROOT/theme/cursor/parts" "$SCRATCH/cursor/"
  : >"$SCRATCH/cursor/names"
  for design in "$@"; do
    cp "$REPO_ROOT/theme/cursor/src/$design.svg" "$SCRATCH/cursor/src/"
    grep "^$design\b" "$REPO_ROOT/theme/cursor/names" >>"$SCRATCH/cursor/names"
  done
}

@test "the theme is made, in both forms" {
  [ ! -e "$BATS_FILE_TMPDIR/failed" ] || { cat "$BATS_FILE_TMPDIR/build.log"; false; }
  grep -qx 'Name=Nova' "$THEME/index.theme"
  # One that inherits is merged with the other, and Hyprland would take a name
  # from whichever folder sorts first.
  [ "$(grep -c '^Inherits' "$THEME/index.theme")" -eq 0 ]
  grep -qx 'name = Nova' "$THEME/manifest.hl"
  # Names from each family: CSS, the cursor font, Qt, a hash Qt and Mozilla ask for.
  [ "$(readlink "$THEME/cursors/left_ptr")" = default ]
  [ "$(readlink "$THEME/cursors/hand2")" = pointer ]
  [ "$(readlink "$THEME/cursors/size_fdiag")" = nwse-resize ]
  [ "$(readlink "$THEME/cursors/e29285e634086352946a0e7090d73106")" = pointer ]
  bsdtar -xOf "$THEME/hyprcursors/pointer.hlc" meta.hl | grep -qx 'define_override = hand2'
  bsdtar -tf "$THEME/hyprcursors/wait.hlc" | grep -qx 'wait-24.svg'
}

@test "every name a toolkit asks for, Adwaita's among them, is in the theme" {
  local name
  for name in $(ls /usr/share/icons/Adwaita/cursors) default pointer text wait progress \
    not-allowed grab grabbing all-resize dnd-ask zoom-in col-resize; do
    [ -e "$THEME/cursors/$name" ] || { echo "no $name"; false; }
  done
}

# One that is not comes from the X server: 16 pixels, black and jagged, at any
# scale.
@test "every name of X11's cursor font is in the theme" {
  local name missing=
  for name in X_cursor arrow based_arrow_down based_arrow_up boat bogosity bottom_left_corner \
    bottom_right_corner bottom_side bottom_tee box_spiral center_ptr circle clock coffee_mug \
    cross cross_reverse crosshair diamond_cross dot dotbox double_arrow draft_large \
    draft_small draped_box exchange fleur gobbler gumby hand1 hand2 heart icon iron_cross \
    left_ptr left_side left_tee leftbutton ll_angle lr_angle man middlebutton mouse pencil \
    pirate plus question_arrow right_ptr right_side right_tee rightbutton rtl_logo sailboat \
    sb_down_arrow sb_h_double_arrow sb_left_arrow sb_right_arrow sb_up_arrow \
    sb_v_double_arrow shuttle sizing spider spraycan star target tcross top_left_arrow \
    top_left_corner top_right_corner top_side top_tee trek ul_angle umbrella ur_angle watch \
    xterm; do
    [ -e "$THEME/cursors/$name" ] || missing+=" $name"
  done
  echo "missing:$missing"
  [ -z "$missing" ]
}

@test "two builds make the same bytes, readable by all, whatever the umask" {
  (umask 077 && "$REPO_ROOT/theme/cursor/build" "$SCRATCH/again" >/dev/null)
  diff <(cd "$THEME" && find . -type f -exec sha256sum {} + | sort -k2) \
    <(cd "$SCRATCH/again" && find . -type f -exec sha256sum {} + | sort -k2)
  [ -z "$(find "$SCRATCH/again" ! -type l ! -perm -444)" ]
}

@test "the spinner has 24 frames at every size, each with its delay" {
  images "$THEME/cursors/wait" >"$SCRATCH/wait"
  [ "$(wc -l <"$SCRATCH/wait")" -eq $((24 * 7)) ]
  [ "$(awk '{ print $1 }' "$SCRATCH/wait" | sort -n | uniq -c | awk '{ print $1 }' | sort -u)" = 24 ]
  [ "$(awk '{ print $4 }' "$SCRATCH/wait" | sort -u)" = 40 ]
}

@test "the pointer clicks at its tip at every size, and the hand at its fingertip" {
  # 4,2.7 and 10.5,2 of 24 units. The hand's is in its ink, a quarter of it at
  # least: in the white edge, it clicks above the finger.
  images "$THEME/cursors/default" | awk '{ s = $1
    if ($2 != int(4 * s / 24 + 0.5) || $3 != int(2.7 * s / 24 + 0.5) || $5 < 96) { print; bad = 1 } }
    END { exit bad || NR != 7 }'
  images "$THEME/cursors/pointer" | awk '{ s = $1
    if ($2 != int(10.5 * s / 24 + 0.5) || $3 != int(2 * s / 24 + 0.5) || $5 < 96 || $6 > 192) { print; bad = 1 } }
    END { exit bad || NR != 7 }'
}

@test "a hotspot off its drawing, or a name no drawing answers to, fails the build" {
  sources default
  echo 'pointer hand2' >>"$SCRATCH/cursor/names"
  sed -i 's/<!-- hotspot [^>]*-->/<!-- hotspot 20 21 -->/' "$SCRATCH/cursor/src/default.svg"
  run "$SCRATCH/cursor/build" "$SCRATCH/theme"
  [ "$status" -ne 0 ]
  [[ $output == *"default: its hotspot 20 21 is off the drawing at 24px"* ]]
  [[ $output == *"no cursor for hand2"* ]]
}

@test "a source element without a known class fails the build" {
  sources default
  sed -i 's|<!-- part dart -->|<path class="bold" d="M0 0H4"/>|' "$SCRATCH/cursor/src/default.svg"
  run "$SCRATCH/cursor/build" --svg "$SCRATCH/svg"
  [ "$status" -ne 0 ]
  [[ $output == *"an unknown class: bold"* ]]
}

# For whoever looks at them: every cursor at three sizes, each pixel drawn
# large, over a dark and a light ground.
@test "sheets of the cursors" {
  local shots=${NOVA_SHOTS:-/tmp/nova-shots}/cursors size ground svg list
  mkdir -p "$shots" "$SCRATCH/png"
  "$REPO_ROOT/theme/cursor/build" --svg "$SCRATCH/svg"
  for size in 24 32 48; do
    list=''
    for svg in "$SCRATCH"/svg/*.svg; do
      [[ ! $svg =~ -[0-9]+\.svg$ || $svg == *-01.svg ]] || continue
      rsvg-convert -w "$size" -h "$size" "$svg" -o "$SCRATCH/png/$(basename "$svg").$size.png"
      list+="$SCRATCH/png/$(basename "$svg").$size.png "
    done
    vips arrayjoin "$list" "$SCRATCH/sheet.v" --across 11 --hspacing $((size + 4)) --vspacing $((size + 4))
    for ground in '30 30 46' '239 241 245'; do
      vips flatten "$SCRATCH/sheet.v" "$SCRATCH/flat.v" --background "$ground"
      vips zoom "$SCRATCH/flat.v" "$shots/$size-${ground%% *}.png" $((96 / size)) $((96 / size))
    done
  done
}
