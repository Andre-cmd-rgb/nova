# shellcheck shell=bash
# installer/install-questions.bash: nova-install's questions, read from an
# answers file or asked one a screen, the summary that ends them, the
# fingerprint enrolled on the way, and the answers file's after= script.
# Sourced by nova-install, never run.

# ------------------------------------------------------------- the questions
#
# The questions themselves are installer/setup.bash's; these are the
# installer's own.

# An answer from the answers file: the last key=value line for the key.
answer() { # key
  sed -n "s/^$1=//p" "$ANSWERS" | tail -n 1
}

# The answers, asked on screen or read from the answers file.
KEYMAP='' DISK_LINE='' FULLNAME='' ACCOUNT='' PASSWORD='' COMPUTER='' TIMEZONE='' FINGERPRINT=''
ENCRYPT=no DISK_PASSPHRASE=''
# Who FINGERPRINT was enrolled for: going back and changing the username
# leaves the print behind.
ENROLLED_FOR=''
# shellcheck disable=SC2034 # ui.bash says it when Ctrl+C stops a question
UI_STOPPED="Stopped. Nothing was changed. To start again: nova-install-start"

# The computer's name offered on its screen: a portable install is a computer
# of its own, on every network it joins, so it has a name of its own too.
default_hostname() {
  ((!PORTABLE)) || echo nova-usb
}

# Why no disk is offered.
no_disk() {
  if ((PORTABLE)); then
    echo "no USB disk to put Nova on. It needs a USB stick or drive of 32 GB or more, besides this one."
  else
    echo "no disk to install on. Nova needs an internal disk of 64 GiB or more."
  fi
}

# --answers: every answer from the file, where a wrong one ends the install
# rather than asking again.
answers_from_file() {
  local line
  KEYMAP=$(answer keymap)
  KEYMAP=${KEYMAP:-us}
  valid_keymap "$KEYMAP" || die "the answers file: no keyboard layout called '$KEYMAP'."
  local disks=()
  mapfile -t disks < <(candidate_disks)
  ((${#disks[@]})) || die "$(no_disk)"
  DISK_LINE=''
  for line in "${disks[@]}"; do
    [[ ${line%%$'\t'*} == "$(answer disk)" ]] && DISK_LINE=$line
  done
  [[ -n $DISK_LINE ]] || die "the answers file names no disk this can install on (disk=$(answer disk))"
  ! disk_in_use "${DISK_LINE%%$'\t'*}" || die "the answers file's disk is in use by the live system"
  FULLNAME=$(answer fullname)
  valid_fullname "$FULLNAME" || die "the answers file: a name without : in it."
  ACCOUNT=$(answer user)
  [[ -n $ACCOUNT ]] || ACCOUNT=$(suggested_username "$FULLNAME")
  valid_username "$ACCOUNT" || die "the answers file: no account can be called '$ACCOUNT'."
  PASSWORD=$(answer password)
  [[ -n $PASSWORD ]] || die "the answers file has no password"
  ((${#PASSWORD} >= MIN_PASSWORD)) || die "the answers file: a password of at least $MIN_PASSWORD characters."
  COMPUTER=$(answer_or hostname nova)
  valid_hostname "$COMPUTER" || die "the answers file: no computer can be called '$COMPUTER'."
  TIMEZONE=$(answer_or timezone UTC)
  valid_timezone "$TIMEZONE" || die "the answers file: no time zone called '$TIMEZONE'."
  ENCRYPT=$(answer_or encrypt no)
  [[ $ENCRYPT == yes || $ENCRYPT == no ]] || die "the answers file: encrypt=yes or encrypt=no."
  DISK_PASSPHRASE=''
  if [[ $ENCRYPT == yes ]]; then
    DISK_PASSPHRASE=$(answer disk_passphrase)
    ((${#DISK_PASSPHRASE} >= MIN_PASSWORD)) ||
      die "the answers file: encrypt=yes needs a disk_passphrase of at least $MIN_PASSWORD characters."
  fi
}

# Whether the internet answers, asked once.
INTERNET=''
internet() {
  if [[ -z $INTERNET ]]; then
    INTERNET=no
    curl -fsI --max-time 10 -o /dev/null https://archive.archlinux.org/ && INTERNET=yes
  fi
  [[ $INTERNET == yes ]]
}

# ------------------------------------------------------------- the screens
#
# One question a screen under the wordmark, as nova usb asks its own: Esc goes
# back a step, Ctrl+C stops with nothing changed. Each step_ function returns 1
# for Esc; the keyboard, you and this computer are installer/setup.bash's. A
# portable install says so under the wordmark.

screen() {
  if ((PORTABLE)); then ui_header "Portable Nova"; else ui_header; fi
}

step_keymap() {
  ui_ask choose_keymap "${KEYMAP:-us}" || return 1
  KEYMAP=$REPLY
  loadkeys "$KEYMAP" >/dev/null 2>&1 || true
}

# What a disk holds, for the list of disks: each partition's label, file
# system and size, the largest first (on a Windows disk, Windows), the ones
# with neither label nor file system left out. With a width, as many as fit,
# and how many more there are; the largest cut short when it alone does not
# fit, so that its label still says whose disk it is.
disk_held() { # disk [width]
  local width=${2:-0} entries=() i out='' more
  mapfile -t entries < <(disk_contents "$1" | awk '{
      label = ""
      if (match($0, /"[^"]*"$/)) label = substr($0, RSTART)
      fs = ($3 == "no") ? "" : $3
      if (fs == "" && label == "") next
      entry = label
      if (fs != "") entry = entry (entry == "" ? "" : " ") fs
      print $2 "\t" entry " " $2
    }' | sort -t $'\t' -k1,1hr -s | cut -f2-)
  for i in "${!entries[@]}"; do
    more=''
    ((i + 1 == ${#entries[@]})) || more="  ·  +$((${#entries[@]} - i - 1)) more"
    if ((width > 0 && ${#out} + (${#out} ? 5 : 0) + ${#entries[i]} + ${#more} > width)); then
      # The largest alone, when there is room for nothing more.
      if [[ -n $out ]]; then
        out+="  ·  +$((${#entries[@]} - i)) more"
      elif ((${#entries[i]} <= width)); then
        out=${entries[i]}
      elif ((width >= 12)); then
        out="${entries[i]:0:width-3}..."
      else
        out="${#entries[@]} partition"
        ((${#entries[@]} == 1)) || out+=s
      fi
      break
    fi
    out+="${out:+  ·  }${entries[i]}"
  done
  printf '%s' "$out"
}

# The list runs wider than the column, to 80 columns from its left edge: what
# each disk holds is what tells a backup drive from the disk to erase.
step_disk() {
  # shellcheck disable=SC2034 # ui_list_width's, for this screen alone
  local UI_LIST_MAX=80
  local disks=() options=() names=() sizes=() models=() i path size model held label selected='' problem=''
  local name_width=0 size_width=0 model_width=0
  mapfile -t disks < <(candidate_disks)
  ((${#disks[@]})) || die "$(no_disk)"
  for i in "${!disks[@]}"; do
    IFS=$'\t' read -r path size model _ _ <<<"${disks[i]}"
    [[ $model != - ]] || model="unknown model"
    names[i]=${path#/dev/} sizes[i]=$(human_size "$size") models[i]=$model
    ((${#names[i]} <= name_width)) || name_width=${#names[i]}
    ((${#sizes[i]} <= size_width)) || size_width=${#sizes[i]}
    ((${#model} <= model_width)) || model_width=${#model}
  done
  # In columns: the name, the size and the model line up, then what is on it,
  # as much as fits beside the cursor.
  for i in "${!disks[@]}"; do
    printf -v label '%-*s  %*s  %-*s' "$name_width" "${names[i]}" "$size_width" "${sizes[i]}" "$model_width" "${models[i]}"
    held=$(disk_held "${disks[i]%%$'\t'*}" $(($(ui_list_width) - 2 - ${#label} - 5)))
    label="$label${held:+  ·  $held}"
    label=${label//[,$'\t']/ }
    label=${label%"${label##*[! ]}"}
    options+=("$label"$'\t'"$i")
    [[ ${disks[i]} != "$DISK_LINE" ]] || selected=$label
  done
  while :; do
    screen
    [[ -z $problem ]] || ui_warn "$problem"
    ui_ask ui_choose "Which disk? Everything on it will be erased." "$selected" "${options[@]}" || return 1
    path=${disks[REPLY]%%$'\t'*}
    if ! disk_in_use "$path"; then
      DISK_LINE=${disks[REPLY]}
      return 0
    fi
    problem="${path#/dev/} is in use. Pick another disk."
  done
}

# Off unless asked for. On, the btrfs partition is LUKS2 and its passphrase is
# asked at every start, before anything else; the EFI partition, which holds
# the kernels, stays plain for the firmware to start them. A choice rather
# than a yes or no, so Esc goes back to the disk.
step_encryption() {
  local off="No" on="Yes, with a passphrase at every startup"
  screen
  ui_ask ui_choose "Encrypt the disk?" "$([[ $ENCRYPT == yes ]] && echo "$on" || echo "$off")" \
    "$off"$'\t'no "$on"$'\t'yes || return 1
  ENCRYPT=$REPLY DISK_PASSPHRASE=''
  [[ $ENCRYPT == yes ]] || return 0
  ui_answered Encryption On
  ui_note "Without the passphrase, nobody can read the disk. Keep it safe."
  ui_ask ui_password "Passphrase" "$MIN_PASSWORD" || return 1
  DISK_PASSPHRASE=$REPLY
}

# Offered when the reader is one fprintd drives. Esc is No here.
step_fingerprint() {
  screen
  if ! ui_ask ui_confirm "Unlock with your fingerprint too?"; then
    FINGERPRINT='' ENROLLED_FOR=''
    return 0
  fi
  until enroll_fingerprint "$ACCOUNT"; do
    ui_warn "That didn't work."
    if ! ui_ask ui_confirm "Try again?"; then
      FINGERPRINT='' ENROLLED_FOR=''
      ui_note "You can add it later in Settings, Lock Screen."
      return 0
    fi
  done
  FINGERPRINT="Right index finger" ENROLLED_FOR=$ACCOUNT
}

# What the install will do, one line each; the screens show it, the answers
# file's install logs it.
summary_lines() {
  local disk size model line
  IFS=$'\t' read -r disk size model _ _ <<<"$DISK_LINE"
  echo "Erase        ${disk#/dev/}  $(human_size "$size")$([[ $model == - ]] || echo "  $model")"
  while IFS= read -r line; do
    [[ -z $line ]] || echo "             $line"
  done < <(disk_contents "$disk")
  ((!PORTABLE)) || echo "Portable     Starts any PC from its boot menu"
  if [[ $ENCRYPT == yes ]]; then
    echo "Encryption   On"
  else
    echo "Encryption   Off: anyone with the disk can read it"
  fi
  echo "Account      $FULLNAME ($ACCOUNT)"
  echo "Computer     $COMPUTER"
  echo "Time zone    $TIMEZONE"
  echo "Keyboard     $KEYMAP"
  [[ -z $FINGERPRINT ]] || echo "Fingerprint  $FINGERPRINT"
}

# The summary: each line's label in grey, and the disk that is erased in the
# warning colour, so it is the first thing read; what is on it now in grey.
summary_box() {
  local line lines=()
  while IFS= read -r line; do
    if [[ $line == Erase\ * ]]; then
      lines+=("$(ui_sgr "$UI_WARN")${line:0:13}$(ui_sgr "$UI_BRIGHT")${line:13}")
    elif [[ ${line:0:13} == *[![:space:]]* ]]; then
      lines+=("$(ui_sgr "$UI_MUTED")${line:0:13}$(ui_sgr "$UI_TEXT")${line:13}")
    else
      lines+=("${line:0:13}$(ui_sgr "$UI_MUTED")${line:13}")
    fi
  done < <(summary_lines)
  ui_box "${lines[@]}"
}

step_summary() {
  local disk=${DISK_LINE%%$'\t'*}
  screen
  summary_box
  echo >&2
  while :; do
    ui_ask ui_input "Type erase to erase ${disk#/dev/} and install Nova." || return 1
    [[ $REPLY != erase ]] || return 0
    ui_warn "Type erase, or press Esc to go back."
  done
}

# The steps in order, Esc stepping back one. The layout is asked only when
# nova-install-start has not asked it already, and the disk only when nova usb
# has not picked it (--portable <disk>).
questions_on_screen() { # fingerprint(yes|no): whether to offer enrolling one
  local steps=() i=0
  KEYMAP=${NOVA_KEYMAP:-}
  valid_keymap "$KEYMAP" || steps+=(keymap)
  [[ -n $PORTABLE_DISK ]] || steps+=(disk)
  steps+=(encryption you)
  [[ $1 != yes ]] || steps+=(fingerprint)
  steps+=(computer summary)
  while ((i < ${#steps[@]})); do
    [[ -z $ENROLLED_FOR || $ENROLLED_FOR == "$ACCOUNT" ]] || FINGERPRINT='' ENROLLED_FOR=''
    if "step_${steps[i]}"; then
      i=$((i + 1))
    elif ((i > 0)); then
      i=$((i - 1))
    else
      die "nothing was changed."
    fi
  done
}

# ------------------------------------------------------------------ fingerprint

# Whether the live system's fprintd has a reader. It starts on this first call,
# and sees only the readers libfprint can drive, which are the ones worth
# setting up.
fingerprint_reader() {
  local devices
  devices=$(busctl --system call net.reactivated.Fprint /net/reactivated/Fprint/Manager \
    net.reactivated.Fprint.Manager GetDevices 2>/dev/null) || return 1
  [[ $devices == "ao "[1-9]* ]]
}

# One finger for the new account, enrolled here on the stick before anything
# is installed; copy_fingerprints moves it into the new system. fprintd files
# prints under a user name, so a stand-in for the account exists here too.
enroll_fingerprint() { # user
  local user=$1 line
  id -u "$user" >/dev/null 2>&1 || useradd -M -s /usr/bin/nologin "$user" >/dev/null 2>&1 || return 1
  info "Touch the reader with your right index finger, then lift it. Again until it says Done."
  { fprintd-enroll -f right-index-finger "$user" 2>&1 || true; } | while IFS= read -r line; do
    case $line in
      *enroll-stage-passed*) info "Again." ;;
      *enroll-retry-scan* | *enroll-swipe-too-short* | *enroll-finger-not-centered* | *enroll-remove-and-retry*)
        info "Not read. Lift your finger and touch again."
        ;;
      *enroll-completed*) info "Done." ;;
    esac
  done
  [[ -n $(find "$FPRINT_DIR/$user" -type f 2>/dev/null) ]]
}

copy_fingerprints() { # user
  [[ -d $FPRINT_DIR/$1 ]] || return 0
  install -d -m 700 "$TARGET/var/lib/fprint"
  cp -a "$FPRINT_DIR/$1" "$TARGET/var/lib/fprint/"
}

# --------------------------------------------------------------- answers file

answer_or() { # key default: the answer, or the default when there is none
  local value=''
  [[ -z $ANSWERS ]] || value=$(answer "$1")
  echo "${value:-$2}"
}

# The answers file's after= script, run as root in the new system once the
# install is done; a relative path is next to the answers file.
run_after() {
  local script
  script=$(answer_or after '')
  [[ -n $script ]] || return 0
  [[ $script == /* ]] || script=${ANSWERS%/*}/$script
  [[ -r $script ]] || die "the answers file's after= script is not there: $script"
  say "Running $script"
  install -m 700 "$script" "$TARGET/root/nova-after"
  in_target /root/nova-after || die "$script failed; the log is in $LOG"
  rm -f "$TARGET/root/nova-after"
}
