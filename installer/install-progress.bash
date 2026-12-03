# shellcheck shell=bash
# installer/install-progress.bash: the install's steps, each one timed into
# the log, and the view that shows them on the screen while they run.
# Sourced by nova-install, never run.

# ------------------------------------------------------------- the install
#
# Each step of the install is timed: its seconds go into the log as it ends,
# as a line of its own (STEP_LINE), and the log ends with a table of them all
# (step_table), so a slow install says where its time went.

STEP_LINE=':: nova-install step:'
STEP='' STEP_STARTED='' INSTALL_STARTED=''

# Microseconds since the epoch, whatever the locale's decimal point.
now_us() { echo "${EPOCHREALTIME//[!0-9]/}"; }

# Seconds since a now_us, to a tenth.
seconds_since() { # microseconds
  local us=$(($(now_us) - $1))
  printf '%d.%d' $((us / 1000000)) $((us / 100000 % 10))
}

log_step() { # label started-microseconds
  printf '%s %s: %s s\n' "$STEP_LINE" "$1" "$(seconds_since "$2")" >>"$LOG"
}

# Runs one step and logs how long it took. A step that fails under set -e
# ends the install where it is, and stopped (the ERR trap) names it.
step() { # label command...
  STEP=$1 STEP_STARTED=$(now_us)
  INSTALL_STARTED=${INSTALL_STARTED:-$STEP_STARTED}
  shift
  printf '\n==> %s\n' "$STEP" >>"$LOG"
  progress_event step "$STEP"
  "$@"
  local status=$?
  log_step "$STEP" "$STEP_STARTED"
  return "$status"
}

# Every step's time, as the log has it, and the whole install's.
step_table() {
  local label seconds
  echo "The install's steps and their times:"
  while IFS=$'\t' read -r label seconds; do
    case $label in
      Packages:*) printf '    %-34s %7s s\n' "${label#Packages: }" "$seconds" ;;
      *) printf '  %-36s %7s s\n' "$label" "$seconds" ;;
    esac
  done < <(sed -n "s/^$STEP_LINE \\(.*\\): \\([0-9.]*\\) s\$/\\1\\t\\2/p" "$LOG")
  [[ -z $INSTALL_STARTED ]] || printf '  %-36s %7s s\n' "In all" "$(seconds_since "$INSTALL_STARTED")"
}

# ------------------------------------------------------------- the progress view
#
# On a screen, the install is one view from the moment erase is typed to its
# end: the wordmark where every question had it, and under it one bar for the
# whole install, how far it has come, and how long it has taken. Nothing
# else: every command's output, and what the install says as it goes, are in
# the log. With an answers file, or no terminal, it is plain lines as before.
#
# The bar moves by what each part weighs (PROGRESS_WEIGHTS, about the tenths
# of a second each took where measured): the packages by pacman's counts, and
# each of their parts by its own weight; the other parts by their clocks,
# slower as they near the time they are expected to take, so that it never
# stands still for long and never reaches the end before the install does.
# It never goes back.
#
# One process draws the view (progress_view), the only one writing to the
# screen, so its clock runs on while a command says nothing for minutes. The
# install tells it what happens, a line at a time, over a pipe
# (progress_event): step (step's), part and count (pacstrap's), and end.
# Nothing else the install runs reaches the screen: its output and errors go
# to the log, it reads nothing from the keyboard, and what is typed meanwhile
# is not shown (progress_start).

PROGRESS=0 PROGRESS_PID='' PROGRESS_ROWS=() PROGRESS_WEIGHTS=() PROGRESS_TTY=''

# The packages' own parts, in pacstrap_feed's order, and what each weighs:
# the keyring and lists, fetching the packages, checking their signatures,
# unpacking them, and the hooks. From the stick onto an NVMe disk they took
# about 2.3, 95.8, 9.1, 13.5 and 5.6 s (a ThinkPad P1, 2026-12-02), the
# fetching a copy of every package off the stick; read in place now
# (pacstrap_conf), it is close to nothing, and the stick's reading falls on
# the signatures' check and the unpacking, or on the questions before them
# (prefetch_packages). Fetching weighs more when the packages come over the
# internet (progress_rows).
PROGRESS_PACKAGE_PARTS=(25 5 90 135 55)

# The part of the install a step is in: said, or into the variable named,
# which starts no subshell (the view asks at each step).
progress_row() { # step [variable]
  local row_label
  case $1 in
    "Checking the packages") row_label="Checking the packages" ;;
    "Partitioning and formatting" | "Subvolumes and swap file" | "Boot configuration") row_label="Preparing the disk" ;;
    "Packages, in all") row_label="Installing the packages" ;;
    "System configuration" | Account | Fingerprint | Services) row_label="Setting up the system" ;;
    "Boot loader") row_label="Installing the boot loader" ;;
    Apps) row_label="Installing the apps" ;;
    *) row_label=Finishing ;;
  esac
  if (($# > 1)); then printf -v "$2" '%s' "$row_label"; else echo "$row_label"; fi
}

# The install's parts, and their weights: the packages are checked only when
# any comes from the internet (ONLINE_TOO set first), the apps installed
# only when the answers do not say apps=no and the internet answers (offline,
# the apps' step only leaves Chrome for later, at once: a part of its own
# would hold the bar short of its end, then jump). Measured as the packages' parts
# were: the disk 1.4 s (some 8 s more encrypted, the key's derivation), the
# system 1.2 s, the boot loader 11.2 s, and Chrome some 35 s; the check and
# the downloads, which depend on the line, are estimates: 1.7 GB at about
# 30 MB/s.
progress_rows() {
  local disk=15 part packages=0
  [[ ${ENCRYPT:-no} != yes ]] || disk=95
  PROGRESS_ROWS=() PROGRESS_WEIGHTS=()
  PROGRESS_PACKAGE_PARTS[1]=5
  if packages_online; then
    PROGRESS_ROWS+=("Checking the packages") PROGRESS_WEIGHTS+=(50)
    PROGRESS_PACKAGE_PARTS[1]=600
  fi
  for part in "${PROGRESS_PACKAGE_PARTS[@]}"; do packages=$((packages + part)); done
  PROGRESS_ROWS+=("Preparing the disk" "Installing the packages" "Setting up the system" "Installing the boot loader")
  PROGRESS_WEIGHTS+=("$disk" "$packages" 15 115)
  if [[ $(answer_or apps yes) != no ]] && internet; then
    PROGRESS_ROWS+=("Installing the apps") PROGRESS_WEIGHTS+=(350)
  fi
  PROGRESS_ROWS+=(Finishing) PROGRESS_WEIGHTS+=(10)
}

# How far a part has come by its clock alone, per mille, into the variable
# named: as the clock says up to four fifths of the time it is expected to
# take, then slower and slower towards 98%, which it never reaches.
# shellcheck disable=SC2034 # its result goes to the caller's variable, by name
progress_by_clock() { # variable elapsed expected (tenths of a second)
  local -n progress_share=$1
  local t=$2 e=$3 knee over
  ((e > 0)) || e=1
  knee=$((e * 4 / 5))
  if ((t <= knee)); then
    progress_share=$((t * 1000 / e))
  else
    over=$((t - knee))
    progress_share=$((800 + 180 * over / (over + e / 2)))
  fi
}

progress_event() { # field...
  ((PROGRESS)) || return 0
  # A view that is gone reads nothing: the pipe would fill, and the install
  # wait at its next line for good. Its lines go to the screen again instead.
  if ! kill -0 "$PROGRESS_PID" 2>/dev/null; then
    progress_restore
    printf '\e[?25h\n' >&2
    return 0
  fi
  local IFS=$'\t' strip=$'\t\n'
  printf '%s\n' "${*//[$strip]/ }" >&7 2>/dev/null || true
}

# m:ss, or h:mm:ss, of a number of tenths of a second, into the variable named.
progress_clock() { # variable tenths
  local s=$(($2 / 10))
  if ((s >= 3600)); then
    printf -v "$1" '%d:%02d:%02d' $((s / 3600)) $((s / 60 % 60)) $((s % 60))
  else
    printf -v "$1" '%d:%02d' $((s / 60)) $((s % 60))
  fi
}

# The view: the wordmark at the height the questions had it (ui_header's), the
# bar under it, and under that how far the install is and its clock. Redrawn
# in place four times a second, and on the install's news at most ten times a
# second, without flicker: each frame paints every row it covers to the
# column's end (\e[K) and clears what is below it (\e[J), so nothing an
# earlier frame, an earlier screen or the kernel wrote stays. When the
# screen changes size (a graphics driver taking the console over, a font
# set), the view gets the console's font for the new size, lays itself out
# again and starts from a cleared screen. It ends at the install's end event,
# with the view as it ended: the bar full, or stopped where the install
# stopped, and the cursor under it. An install that dies without one (killed,
# say) ends it too: the view gives the keyboard its echo back, as
# progress_end would have, and the cursor. A frame, and a step's news, start no
# process (each frame ran tail, grep and tr, five processes, four times a
# second, the install long, and a loaded computer took seconds to start the
# view and end it).
progress_view() {
  set +eu
  trap - ERR
  # Counted in characters, the bar's halves too.
  local LC_ALL=C.UTF-8
  # The install's shell, which started this one.
  local install=$$
  local cols rows head width margin pad resized=1 line
  local kind a b i w all=0 at=-1 started now row_started last=0
  local part=0 part_started n=0 total=0 best=0
  local c_text c_muted c_accent c_error c_track
  ui_sgr "$UI_TEXT" c_text
  ui_sgr "$UI_MUTED" c_muted
  ui_sgr "$UI_ACCENT" c_accent
  ui_sgr "$UI_ERROR" c_error
  ui_sgr "$UI_TRACK" c_track
  for w in "${PROGRESS_WEIGHTS[@]}"; do all=$((all + w)); done
  ((all > 0)) || all=1
  started=${EPOCHREALTIME//[!0-9]/} row_started=$started part_started=$started
  trap 'resized=1' WINCH

  # The screen's size, the column and the wordmark above it, from a cleared
  # screen: at the start, and after the screen changes size. Each of the
  # wordmark's lines, the blank ones too, is painted to the column's end.
  layout() {
    resized=0
    ui_console_refit
    cols=$(ui_columns) rows=$(ui_rows)
    width=$(ui_frame_width "$cols") margin=$(ui_margin "$cols")
    printf -v pad '%*s' "$margin" ''
    head=$(COLUMNS=$cols LINES=$rows ui_header 2>&1 && printf .)
    head=${head%.}
    head=${head//$'\n'/$'\e[K\n'}
    printf '\e[?25l\e[0m\e[H\e[2J' >&2
  }

  # The step of an install's part, by its label, into the variable named:
  # -1 for none.
  # shellcheck disable=SC2034 # its result goes to the caller's variable, by name
  row_of() { # variable label
    local -n row_index=$1
    local name r
    progress_row "$2" name
    row_index=-1
    for r in "${!PROGRESS_ROWS[@]}"; do
      [[ ${PROGRESS_ROWS[r]} != "$name" ]] || { row_index=$r; return; }
    done
  }

  # How far the packages have come, per mille: their parts before this one,
  # and this one by pacman's counts (fetching, unpacking, the hooks) or by
  # its clock.
  # shellcheck disable=SC2034 # its result goes to the caller's variable, by name
  packages_reached() { # variable
    local -n packages_share=$1
    local i sum=0 before=0 part_share=0 weight=${PROGRESS_PACKAGE_PARTS[part]:-0}
    for i in "${!PROGRESS_PACKAGE_PARTS[@]}"; do
      sum=$((sum + PROGRESS_PACKAGE_PARTS[i]))
      ((i >= part)) || before=$((before + PROGRESS_PACKAGE_PARTS[i]))
    done
    ((sum > 0)) || sum=1
    if ((part != 0 && part != 2 && total > 0)); then
      part_share=$((n * 1000 / total))
      ((part_share <= 1000)) || part_share=1000
    else
      progress_by_clock part_share $(((now - part_started) / 100000)) "$weight"
    fi
    packages_share=$(((before * 1000 + weight * part_share) / sum))
  }

  # How far the whole install has come, per mille.
  # shellcheck disable=SC2034 # its result goes to the caller's variable, by name
  reached() { # variable
    local -n install_share=$1
    local i before=0 row_share=0 weight
    if ((at < 0)); then
      install_share=0
      return
    fi
    for ((i = 0; i < at; i++)); do before=$((before + PROGRESS_WEIGHTS[i])); done
    weight=${PROGRESS_WEIGHTS[at]:-0}
    if [[ ${PROGRESS_ROWS[at]} == "Installing the packages" ]]; then
      packages_reached row_share
    else
      progress_by_clock row_share $(((now - row_started) / 100000)) "$weight"
    fi
    install_share=$(((before * 1000 + weight * row_share) / all))
  }

  frame() { # [ok|fail]: the last one
    local out clock left filled full empty shown fill=$c_accent
    ((!resized)) || layout
    now=${EPOCHREALTIME//[!0-9]/}
    reached shown
    ((shown <= best)) || best=$shown
    [[ ${1:-} != ok ]] || best=1000
    progress_clock clock $(((now - started) / 100000))
    left="$((best / 10))%"
    if [[ ${1:-} == fail ]]; then
      left="Stopped at $left"
      fill=$c_error
    fi
    filled=$((best * width / 1000))
    printf -v full '%*s' "$filled" ''
    printf -v empty '%*s' $((width - filled)) ''
    out="$pad$fill${full// /$UI_BAR_GLYPH}$c_track${empty// /$UI_BAR_GLYPH}"$'\e[0m\e[K\n\e[K\n'
    w=$((width - ${#left} - ${#clock}))
    ((w >= 1)) || w=1
    printf -v line '%s%s%s%*s%s%s\e[0m\e[K\n' "$pad" "$c_text" "$left" "$w" '' "$c_muted" "$clock"
    out+=$line
    printf '\e[H%s%s\e[J' "$head" "$out" >&2
    last=$now
  }

  # An event cut by the clock, or by a change of the screen's size: read -t,
  # its time up halfway through a line (the view held up by a loaded
  # computer, or the line just come), keeps what it read of it, gone from the
  # pipe, and the rest came as an event of its own, which was none; a lost end
  # left the view drawing for good. What was read is put before the rest as
  # it comes.
  local event='' pending='' status
  while :; do
    if ! kill -0 "$install" 2>/dev/null; then
      [[ -z $PROGRESS_TTY ]] || stty "$PROGRESS_TTY" <&2 2>/dev/null
      printf '\e[0m\e[?25h\n' >&2
      exit 0
    fi
    status=0
    IFS= read -r -t 0.25 event || status=$?
    ((status <= 128)) || pending+=$event
    if ((status == 0)); then
      IFS=$'\t' read -r kind a b _ <<<"$pending$event"
      pending=''
      case $kind in
        step)
          row_of i "$a"
          if ((i >= 0 && i != at)); then
            at=$i row_started=${EPOCHREALTIME//[!0-9]/} part_started=$row_started
            part=0 n=0 total=0
          fi
          ;;
        part)
          case $a in
            "Checking signatures") part=2 ;;
            Installing) part=3 ;;
            "Running hooks") part=4 ;;
            *) part=1 ;;
          esac
          part_started=${EPOCHREALTIME//[!0-9]/} n=0 total=${b:-0}
          ;;
        count) n=$a total=$b ;;
        end)
          frame "$a"
          printf '\e[?25h' >&2
          exit 0
          ;;
      esac
      now=${EPOCHREALTIME//[!0-9]/}
      ((now - last < 100000)) && continue
    fi
    frame
  done
}

# The view, when there is a screen to draw it on; otherwise the install's
# lines, as they come. Under the view, the install writes nothing to the
# screen and reads nothing from the keyboard: its output and its errors go to
# the log, its input is empty, and the keyboard's echo is off, so a key
# pressed meanwhile (the fingerprint reader's button, a restless hand)
# leaves no mark on the view. All three come back at its end.
progress_start() {
  local fifo
  [[ -t 2 ]] || return 0
  fifo=$(mktemp -u /tmp/nova-progress.XXXXXX)
  mkfifo -m 600 "$fifo"
  # Read and write: the install never blocks opening it, and never dies of
  # a closed pipe. The view stops at the end event, not at the pipe's end,
  # since a program the install starts may keep it open.
  exec 7<>"$fifo"
  rm -f -- "$fifo"
  # The keyboard's settings before the view, which it also has, to give them
  # back should the install die.
  PROGRESS_TTY=$(stty -g <&2 2>/dev/null) || PROGRESS_TTY=''
  progress_view <&7 &
  PROGRESS_PID=$!
  [[ -z $PROGRESS_TTY ]] || stty -echo <&2 2>/dev/null || true
  exec 8>&2 2>>"$LOG" 9>&1 1>>"$LOG" 6<&0 0</dev/null
  PROGRESS=1
}

# The screen and the keyboard back, as they were before the view.
progress_restore() {
  PROGRESS=0
  exec 2>&8 1>&9 0<&6 8>&- 9>&- 6<&- 7>&-
  [[ -z $PROGRESS_TTY ]] || stty "$PROGRESS_TTY" <&2 2>/dev/null || true
  PROGRESS_TTY=''
}

# The view's last frame, and the screen back for the lines after it.
progress_end() { # ok|fail
  ((PROGRESS && !BASH_SUBSHELL)) || return 0
  local i
  progress_event end "$1"
  # Gone already, and the screen given back (progress_event).
  ((PROGRESS)) || return 0
  for ((i = 0; i < 50; i++)); do
    kill -0 "$PROGRESS_PID" 2>/dev/null || break
    sleep 0.1
  done
  kill "$PROGRESS_PID" 2>/dev/null || true
  wait "$PROGRESS_PID" 2>/dev/null || true
  progress_restore
  printf '\e[?25h' >&2
}

# Under a failed install's view: the log's last lines, where what went wrong
# usually is, and where the whole log is.
progress_tail() {
  local width
  width=$(($(ui_frame_width) - 2))
  echo >&2
  ui_note "The log's last lines:"
  ui_note "$(grep -v "^$STEP_LINE" "$LOG" | tail -n 12 | tr -d '\000-\010\013-\037' | cut -c "1-$width" | sed 's/^/  /')"
  echo >&2
  ui_note "The whole log: $LOG"
}
