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
# end, not every command's output scrolling by: under the wordmark and the
# steps, the part it is in, one bar for the whole install with how far it
# has come and how long it has taken, and under them, in grey, the log's
# last lines as they are written. What would have scrolled by goes to the
# log. With an answers file, or no terminal, it is plain lines as before.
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
# (progress_event): step (step's), say, info and warn (a part's
# words), part and count (pacstrap's), and end.

PROGRESS=0 PROGRESS_PID='' PROGRESS_ROWS=() PROGRESS_WEIGHTS=() PROGRESS_TITLE=()

# The packages' own parts, in pacstrap_feed's order, and what each weighs:
# the keyring and lists, fetching the packages, checking their signatures,
# unpacking them, and the hooks. From the stick onto an NVMe disk they took
# 1.5, 4.9, 12.8, 26.4 and 11.1 s (2026-11-29); fetching weighs more when the
# packages come over the internet (progress_rows).
PROGRESS_PACKAGE_PARTS=(15 50 130 260 110)

# The part of the view a step is in: said, or into the variable named,
# which starts no subshell (the view asks at each step).
progress_row() { # step [variable]
  local row_label
  case $1 in
    "Checking the packages") row_label="Checking the packages" ;;
    "Partitioning and formatting" | "Subvolumes and swap file" | "Boot configuration") row_label="Preparing the disk" ;;
    "Packages, in all") row_label="Installing the packages" ;;
    "System configuration" | Snapshots | Account | Fingerprint | Services) row_label="Setting up the system" ;;
    "Boot loader") row_label="Installing the boot loader" ;;
    Apps) row_label="Installing the apps" ;;
    *) row_label=Finishing ;;
  esac
  if (($# > 1)); then printf -v "$2" '%s' "$row_label"; else echo "$row_label"; fi
}

# The view's parts for this install, and their weights: the packages are
# checked only when any comes from the internet (ONLINE_TOO set first), the
# apps installed only when the answers do not say apps=no. Measured as the
# packages' parts were, the disk took 0.4 s (8.3 s encrypted, the key's
# derivation), the system 1.7 s and the boot loader 30.6 s; the check, the
# downloads and the apps, which depend on the line and the AUR, are
# estimates: 1.7 GB at about 30 MB/s, and some 25 s each for VS Code, the
# mise tools (Node, Claude Code, Codex) and Chrome when it is built.
progress_rows() {
  local disk=10 apps=600 part packages=0
  [[ ${ENCRYPT:-no} != yes ]] || disk=85
  [[ ${BROWSER:-} != chrome ]] || apps=850
  PROGRESS_ROWS=() PROGRESS_WEIGHTS=()
  PROGRESS_PACKAGE_PARTS[1]=50
  if packages_online; then
    PROGRESS_ROWS+=("Checking the packages") PROGRESS_WEIGHTS+=(50)
    PROGRESS_PACKAGE_PARTS[1]=600
  fi
  for part in "${PROGRESS_PACKAGE_PARTS[@]}"; do packages=$((packages + part)); done
  PROGRESS_ROWS+=("Preparing the disk" "Installing the packages" "Setting up the system" "Installing the boot loader")
  PROGRESS_WEIGHTS+=("$disk" "$packages" 20 310)
  if [[ $(answer_or apps yes) != no ]]; then
    PROGRESS_ROWS+=("Installing the apps") PROGRESS_WEIGHTS+=("$apps")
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
    PROGRESS=0
    exec 2>&8 8>&- 7>&-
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

# The view: the header of the Install step, PROGRESS_TITLE under it, the part
# running, the bar and the clock, the last warnings, and the log's last
# lines. Redrawn in place, never cleared, so it does not flicker: four times
# a second, and on the install's news, at most ten times a second. It ends
# at the install's end event, with the view as it ended: the bar full, or
# stopped where the install stopped. A frame, and a step's news, start no
# process: the log is read on from where the last frame left it, on a
# descriptor of the view's own, and kept to its last lines (each frame ran
# tail, grep and tr, five processes, four times a second, the install long,
# and a loaded computer took seconds to start the view and end it).
progress_view() {
  set +eu
  trap - ERR
  # Counted in characters, the bar's blocks too.
  local LC_ALL=C.UTF-8
  local cols rows head head_lines head_rows kind a b c i w all=0 at=-1 started now row_started last=0
  local detail='' part=0 part_name='' part_started n=0 total=0 item='' best=0 tail_n=0
  local -a warnings=() log_last=()
  local log_fd='' log_part='' log_text=''
  local c_text c_bright c_muted c_accent c_warn c_error c_good width margin pad
  cols=$(ui_columns) rows=$(ui_rows)
  width=$(ui_frame_width "$cols") margin=$(ui_margin "$cols")
  printf -v pad '%*s' "$margin" ''
  ui_sgr "$UI_TEXT" c_text
  ui_sgr "$UI_BRIGHT" c_bright
  ui_sgr "$UI_MUTED" c_muted
  ui_sgr "$UI_ACCENT" c_accent
  ui_sgr "$UI_WARN" c_warn
  ui_sgr "$UI_ERROR" c_error
  ui_sgr "$UI_GOOD" c_good
  for w in "${PROGRESS_WEIGHTS[@]}"; do all=$((all + w)); done
  ((all > 0)) || all=1
  started=${EPOCHREALTIME//[!0-9]/} row_started=$started part_started=$started

  # The header, with the wordmark where it leaves room for the bar and a
  # few of the log's lines, the name alone where it does not; and how many
  # of the log's lines fit under the rest.
  header() { # [lines it is drawn for]
    head_rows=${1:-$rows}
    head=$(COLUMNS=$cols LINES=$head_rows ui_header 2>&1)
    head_lines=$(grep -c '' <<<"$head")
  }
  header
  ((rows - head_lines >= ${#PROGRESS_TITLE[@]} + 12)) || header 33
  tail_n=$((rows - head_lines - ${#PROGRESS_TITLE[@]} - 9))
  ((tail_n <= 10)) || tail_n=10
  ((tail_n >= 2)) || tail_n=0
  printf '\e[?25l\e[H\e[2J' >&2

  # The row of a step, by its label, into the variable named: -1 for none.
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

  # A line of the log as the view shows it, into log_text, without control
  # characters; false for one it leaves out: the steps' times, a blank one.
  log_clean() { # line
    log_text=${1//[$'\001'-$'\010'$'\013'-$'\037']/}
    [[ $1 != "$STEP_LINE"* && -n ${log_text//[[:space:]]/} ]]
  }

  # The log's lines written since the last look, read on its own descriptor
  # (opened once there is a log): its last ten ended lines into log_last,
  # and the one being written, so far, into log_part.
  log_read() {
    local text
    if [[ -z $log_fd ]]; then
      [[ -r $LOG ]] || return 0
      { exec {log_fd}<"$LOG"; } 2>/dev/null || return 0
    fi
    while IFS= read -r -u "$log_fd" text; do
      if log_clean "$log_part$text"; then
        log_last+=("$log_text")
        ((${#log_last[@]} <= 10)) || log_last=("${log_last[@]:1}")
      fi
      log_part=''
    done
    log_part+=$text
  }

  # A line of the column: text at its left edge, and some at its right.
  line() { # colour text [right-colour right]
    local right=${4:-} text
    text=${2:0:$((width - ${#right} - 1))}
    printf -v line '%s%s%s%s%*s\e[0m\e[K\n' "$pad" "$1" "$text" "${3:-}" $((width - ${#text})) "$right"
    out+=$line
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
    local out='' label clock what filled full empty fill=$c_accent shown i log=()
    now=${EPOCHREALTIME//[!0-9]/}
    reached shown
    ((shown <= best)) || best=$shown
    [[ ${1:-} != ok ]] || best=1000
    progress_clock clock $(((now - started) / 100000))
    for label in "${PROGRESS_TITLE[@]}"; do line "$c_muted" "$label"; done
    out+=$'\e[K\n'
    # The part, and how far the whole install is.
    label=${PROGRESS_ROWS[at]:-Starting}
    case ${1:-} in
      ok) line "$c_good" "Done" "$c_bright" "100%" ;;
      fail)
        line "$c_error" "Stopped: $label" "$c_error" "$((best / 10))%"
        fill=$c_error
        ;;
      *) line "$c_bright" "$label" "$c_bright" "$((best / 10))%" ;;
    esac
    filled=$((best * width / 1000))
    printf -v full '%*s' "$filled" ''
    printf -v empty '%*s' $((width - filled)) ''
    out+="$pad$fill${full// /█}$c_muted${empty// /░}"$'\e[0m\e[K\n'
    # What it does now, and the clock.
    what=''
    if [[ ${1:-} == ok ]]; then
      what="In all"
    elif [[ -n $part_name ]]; then
      what=$part_name
      ((total <= 0 || n <= 0)) || what+=" $n of $total"
      [[ -z $item ]] || what+="  ·  $item"
    elif [[ $detail != "$label" ]]; then
      what=$detail
    fi
    line "$c_text" "$what" "$c_muted" "$clock"
    if ((${#warnings[@]})); then
      out+=$'\e[K\n'
      # The last three.
      i=$((${#warnings[@]} > 3 ? ${#warnings[@]} - 3 : 0))
      for label in "${warnings[@]:i}"; do line "$c_warn" "$label"; done
    fi
    # The log's last lines, in grey, while it runs: as many as fit under
    # the warnings.
    if [[ -z ${1:-} ]] && ((tail_n - ${#warnings[@]} - (${#warnings[@]} ? 1 : 0) >= 2)); then
      out+=$'\e[K\n'
      log_read
      log=("${log_last[@]}")
      # The line being written shows as it is so far.
      ! log_clean "$log_part" || log+=("$log_text")
      i=$((${#log[@]} - (tail_n - ${#warnings[@]} - (${#warnings[@]} ? 1 : 0))))
      ((i >= 0)) || i=0
      for label in "${log[@]:i}"; do line "$c_muted" "  $label"; done
    fi
    if [[ ${1:-} == ok ]]; then
      # The last one under the steps all ticked, in the header the view
      # had: one of another height would leave the old one's rows on screen.
      UI_AT='*'
      header "$head_rows"
    elif [[ ${1:-} == fail ]]; then
      # Under the name alone, to leave room for the error and the log's
      # last lines.
      header 33
      printf '\e[2J' >&2
    fi
    printf '\e[H%s\n\n%s\e[J' "$head" "$out" >&2
    last=$now
  }

  # An event cut by the clock: read -t, its time up halfway through a line
  # (the view held up by a loaded computer, or the line just come), keeps
  # what it read of it, gone from the pipe, and the rest came as an event of
  # its own, which was none; a lost end left the view drawing for good. What
  # was read is put before the rest as it comes.
  local event='' pending='' status
  while :; do
    status=0
    IFS= read -r -t 0.25 event || status=$?
    ((status <= 128)) || pending+=$event
    if ((status == 0)); then
      IFS=$'\t' read -r kind a b c <<<"$pending$event"
      pending=''
      case $kind in
        step)
          row_of i "$a"
          if ((i >= 0 && i != at)); then
            at=$i row_started=${EPOCHREALTIME//[!0-9]/} part_started=$row_started
            detail='' part=0 part_name='' n=0 total=0 item=''
          fi
          ;;
        say | info) detail=$a ;;
        warn) warnings+=("$a") ;;
        part)
          case $a in
            "Checking signatures") part=2 ;;
            Installing) part=3 ;;
            "Running hooks") part=4 ;;
            *) part=1 ;;
          esac
          part_name=$a part_started=${EPOCHREALTIME//[!0-9]/} n=0 total=${b:-0} item=''
          ;;
        count) n=$a total=$b item=$c ;;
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

# The view, when there is a screen to draw it on; otherwise the Install
# step's header and its title, and the install's lines under it.
progress_start() {
  local fifo title
  if [[ ! -t 2 ]]; then
    screen Install
    for title in "${PROGRESS_TITLE[@]}"; do info "$title"; done
    return 0
  fi
  # shellcheck disable=SC2034 # ui.bash's header reads it
  UI_AT=Install
  fifo=$(mktemp -u /tmp/nova-progress.XXXXXX)
  mkfifo -m 600 "$fifo"
  # Read and write: the install never blocks opening it, and never dies of
  # a closed pipe. The view stops at the end event, not at the pipe's end,
  # since a program the install starts may keep it open.
  exec 7<>"$fifo"
  rm -f -- "$fifo"
  progress_view <&7 &
  PROGRESS_PID=$!
  exec 8>&2 2>>"$LOG"
  PROGRESS=1
}

# The view's last frame, and the screen back for the lines after it.
progress_end() { # ok|fail
  ((PROGRESS && !BASH_SUBSHELL)) || return 0
  local i
  progress_event end "$1"
  # Gone already, and the screen given back (progress_event).
  ((PROGRESS)) || return 0
  PROGRESS=0
  for ((i = 0; i < 50; i++)); do
    kill -0 "$PROGRESS_PID" 2>/dev/null || break
    sleep 0.1
  done
  kill "$PROGRESS_PID" 2>/dev/null || true
  wait "$PROGRESS_PID" 2>/dev/null || true
  exec 2>&8 8>&- 7>&-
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
