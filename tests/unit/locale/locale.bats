#!/usr/bin/env bats

# nova locale and its root half, nova-locale-apply: the language apps use and
# the region's formats, in the account's own locale.conf, and a locale glibc
# supports made ready when none is. glibc's tree, /etc/locale.gen, the
# archive (`locale -a`, localedef), pkexec, the update's lock and the
# session's environment (systemctl, dbus-update-activation-environment) are
# the test's own, in a scratch folder: nothing here touches this computer's
# locales or the session it runs in.

load ../test_helper

setup() {
  setup_scratch
  export HOME="$SCRATCH/home" CALLS="$SCRATCH/calls" MADE="$SCRATCH/made"
  export NOVA_I18N="$SCRATCH/i18n" NOVA_LOCALE_GEN="$SCRATCH/etc/locale.gen" NOVA_LOCALE_CONF="$SCRATCH/etc/locale.conf"
  export NOVA_LOCALE_ALIAS="$SCRATCH/locale.alias" NOVA_PACMAN_LOCK="$SCRATCH/db.lck" NOVA_LOCALE_LOCK="$SCRATCH/locale.lock"
  export NOVA_UPDATE_LOCK="$SCRATCH/nova-update.lock"
  export NOVA_LOCALE_APPLY="$REPO_ROOT/data/locale/nova-locale-apply"
  mkdir -p "$HOME" "$NOVA_I18N/locales" "$SCRATCH/etc" "$SCRATCH/bin"
  printf 'SUPPORTED-LOCALES=\\\n' >"$NOVA_I18N/SUPPORTED"
  printf '%s\n' 'C.UTF-8 UTF-8' 'de_DE.UTF-8 UTF-8' 'de_DE ISO-8859-1' 'en_GB.UTF-8 UTF-8' 'en_US.UTF-8 UTF-8' \
    'eo UTF-8' 'it_IT.UTF-8 UTF-8' 'it_IT ISO-8859-1' 'sr_RS@latin UTF-8' >>"$NOVA_I18N/SUPPORTED"
  ident de_DE German Germany
  ident en_GB "British English" "United Kingdom"
  ident en_US "American English" "United States"
  ident eo Esperanto ""
  ident it_IT Italian Italy
  ident sr_RS@latin Serbian Serbia
  printf '#de_DE.UTF-8 UTF-8  \n#de_DE ISO-8859-1  \nen_US.UTF-8 UTF-8  \n#it_IT.UTF-8 UTF-8  \n' >"$NOVA_LOCALE_GEN"
  printf 'LANG=en_US.UTF-8\n' >"$NOVA_LOCALE_CONF"
  printf 'C\nC.utf8\nPOSIX\nen_US.utf8\n' >"$MADE"
  : >"$NOVA_LOCALE_ALIAS"
  # The archive: what localedef makes, `locale -a` lists, as glibc names it.
  printf '#!/bin/bash\ncat "$MADE"\n' >"$SCRATCH/bin/locale"
  cat >"$SCRATCH/bin/localedef" <<'STUB'
#!/bin/bash
echo "localedef $*" >>"$CALLS"
name=${!#}
[[ $name != *.UTF-8* ]] || name=${name/.UTF-8/.utf8}
[[ -n ${LOCALEDEF_FAILS:-} ]] || echo "$name" >>"$MADE"
exit "${LOCALEDEF_STATUS:-0}"
STUB
  printf '#!/bin/bash\necho "pkexec $*" >>"$CALLS"\nexec "$@"\n' >"$SCRATCH/bin/pkexec"
  printf '#!/bin/bash\necho "systemctl $*" >>"$CALLS"\n' >"$SCRATCH/bin/systemctl"
  printf '#!/bin/bash\necho "dbus $*" >>"$CALLS"\n' >"$SCRATCH/bin/dbus-update-activation-environment"
  chmod +x "$SCRATCH"/bin/*
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() { teardown_scratch; }

# A glibc locale's description, as its file has it.
ident() { # name language territory
  printf 'comment_char %%\nLC_IDENTIFICATION\ntitle      "%s locale"\nlanguage   "%s"\nterritory  "%s"\nEND LC_IDENTIFICATION\n\nLC_CTYPE\ncopy "i18n"\nEND LC_CTYPE\n' \
    "$2" "$2" "$3" >"$NOVA_I18N/locales/$1"
}

locale_() { "$REPO_ROOT/src/cli/bin/nova-locale" "$@"; }
apply() { "$REPO_ROOT/data/locale/nova-locale-apply" "$@"; }
own() { cat "$HOME/.config/locale.conf"; }

@test "the language and region are the system's until the account has its own" {
  run locale_ --json
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.language, .region, .own]' <<<"$output")" = '[{"locale":"en_US.UTF-8","language":"English","territory":"United States"},{"locale":"en_US.UTF-8","language":"English","territory":"United States"},false]' ]
  run locale_
  [ "${lines[0]}" = "Language: English (United States)" ]
  [ "${lines[1]}" = "Region: United States (English)" ]
}

@test "the locales offered are glibc's UTF-8 ones, named, and which are made" {
  run locale_ list --json
  [ "$status" -eq 0 ]
  [ "$(jq -c 'map(.locale)' <<<"$output")" = '["en_GB.UTF-8","en_US.UTF-8","eo","de_DE.UTF-8","it_IT.UTF-8","sr_RS@latin"]' ]
  # glibc's "British English" is English, in the United Kingdom.
  [ "$(jq -c '.[0] | [.language, .territory]' <<<"$output")" = '["English","United Kingdom"]' ]
  [ "$(jq -c 'map(select(.made) | .locale)' <<<"$output")" = '["en_US.UTF-8"]' ]
  [ "$(jq -c '.[] | select(.locale == "sr_RS@latin") | [.language, .territory]' <<<"$output")" = '["Serbian","Serbia, Latin"]' ]
}

@test "a language made already is the account's at once: the system's lines first, LANG its own" {
  # LANGUAGE and LC_MESSAGES would keep apps in theirs: they go.
  printf 'LANG=en_US.UTF-8\nLANGUAGE=de_DE:en\nLC_PAPER=de_DE.UTF-8\nLC_MESSAGES=de_DE.UTF-8\n' >"$NOVA_LOCALE_CONF"
  run locale_ language en_US.UTF-8
  [ "$status" -eq 0 ]
  [[ $output == "Apps you open from now on are in English (United States); log out to have it everywhere." ]]
  [ "$(own)" = "$(printf 'LC_PAPER=de_DE.UTF-8\nLANG=en_US.UTF-8')" ]
  fails grep -q pkexec "$CALLS"
}

@test "a language not made yet is made through polkit, listed for glibc's updates, and alone" {
  run locale_ language it_IT.UTF-8
  [ "$status" -eq 0 ]
  grep -qx "pkexec $NOVA_LOCALE_APPLY generate it_IT.UTF-8" "$CALLS"
  grep -qx "localedef -i it_IT -c -f UTF-8 -A $NOVA_LOCALE_ALIAS it_IT.UTF-8" "$CALLS"
  [ "$(grep -c localedef "$CALLS")" -eq 1 ]
  # Its line out of the comments, the rest as it was.
  [ "$(cat "$NOVA_LOCALE_GEN")" = "$(printf '#de_DE.UTF-8 UTF-8  \n#de_DE ISO-8859-1  \nen_US.UTF-8 UTF-8  \nit_IT.UTF-8 UTF-8  ')" ]
  [ "$(own)" = LANG=it_IT.UTF-8 ]
  [ "$(locale_ --json | jq -c '[.language.locale, .region.locale]')" = '["it_IT.UTF-8","it_IT.UTF-8"]' ]
}

@test "the region sets every format, and keeps the language and the lines of the account's own" {
  mkdir -p "$HOME/.config"
  printf '# mine\nLANG=en_US.UTF-8\nLC_COLLATE=C.UTF-8\nLC_TIME=it_IT.UTF-8\n' >"$HOME/.config/locale.conf"
  run locale_ region sr_RS@latin
  [ "$status" -eq 0 ]
  [ "$output" = "Apps you open from now on use the formats of Serbia, Latin; log out to have them everywhere." ]
  [ "$(own)" = "$(printf '# mine\nLANG=en_US.UTF-8\nLC_COLLATE=C.UTF-8\nLC_TIME=sr_RS@latin\nLC_NUMERIC=sr_RS@latin\nLC_MONETARY=sr_RS@latin\nLC_MEASUREMENT=sr_RS@latin\nLC_PAPER=sr_RS@latin')" ]
  # Not in locale.gen at all: added at its end.
  [ "$(tail -n 1 "$NOVA_LOCALE_GEN")" = "sr_RS@latin UTF-8" ]
  grep -qx "localedef -i sr_RS@latin -c -f UTF-8 -A $NOVA_LOCALE_ALIAS sr_RS@latin" "$CALLS"
  [ "$(locale_ --json | jq -c '[.language.locale, .region.locale, .region.territory]')" = '["en_US.UTF-8","sr_RS@latin","Serbia, Latin"]' ]
}

@test "a change goes to the session's environment, for what it starts from now on, as the next login would have it" {
  mkdir -p "$HOME/.config"
  # LC_TIME's locale is not made: apps would fall back to C, with a warning.
  printf 'LANG=en_US.UTF-8\nLC_TIME=xx_XX.UTF-8\nLC_PAPER=$(id)\n' >"$HOME/.config/locale.conf"
  run locale_ region it_IT.UTF-8
  [ "$status" -eq 0 ]
  grep -qx 'systemctl --user set-environment LANG=en_US.UTF-8 LC_NUMERIC=it_IT.UTF-8 LC_TIME=it_IT.UTF-8 LC_MONETARY=it_IT.UTF-8 LC_PAPER=it_IT.UTF-8 LC_MEASUREMENT=it_IT.UTF-8' "$CALLS"
  grep -qx 'systemctl --user unset-environment LANGUAGE LC_CTYPE LC_COLLATE LC_MESSAGES LC_NAME LC_ADDRESS LC_TELEPHONE LC_IDENTIFICATION' "$CALLS"
  grep -qx 'dbus LANG=en_US.UTF-8 LC_NUMERIC=it_IT.UTF-8 LC_TIME=it_IT.UTF-8 LC_MONETARY=it_IT.UTF-8 LC_PAPER=it_IT.UTF-8 LC_MEASUREMENT=it_IT.UTF-8 LANGUAGE= LC_CTYPE= LC_COLLATE= LC_MESSAGES= LC_NAME= LC_ADDRESS= LC_TELEPHONE= LC_IDENTIFICATION=' "$CALLS"
  # A value that is no locale's name, or not made, is none; LANG, C.UTF-8.
  : >"$CALLS"
  printf 'LANG=xx_XX.UTF-8\nLC_COLLATE=$(id)\n' >"$HOME/.config/locale.conf"
  locale_ region en_US.UTF-8
  grep -x 'systemctl --user set-environment LANG=C.UTF-8 LC_NUMERIC=en_US.UTF-8 .*' "$CALLS"
  grep 'systemctl --user unset-environment .*LC_COLLATE' "$CALLS"
}

@test "locale.conf's lines are read as 10-nova and nova-launch read them" {
  # In UTF-8, as a session runs it: an em space and a byte that is not
  # UTF-8 are read as in C all the same.
  export LC_ALL=C.UTF-8
  mkdir -p "$HOME/.config"
  # The file 10-nova's and nova-launch's tests read too, which says what it
  # sets.
  cp "$REPO_ROOT/tests/unit/session/fixtures/locale.conf" "$HOME/.config/locale.conf"
  run locale_ --json
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.language.locale, .region.locale, .own]' <<<"$output")" = '["it_IT.UTF-8","en_GB.UTF-8",true]' ]
  # Every variable, as the session is told them once the region is set:
  # the locales the lines passed over name are made, so that it is the
  # reading that leaves them out. The lines kept are kept as they were.
  printf 'en_GB.utf8\nit_IT.utf8\n' >>"$MADE"
  locale_ region en_GB.UTF-8
  grep -qx 'systemctl --user set-environment LANG=it_IT.UTF-8 LANGUAGE=it:en LC_NUMERIC=en_GB.UTF-8 LC_TIME=en_GB.UTF-8 LC_MONETARY=en_GB.UTF-8 LC_PAPER=en_GB.UTF-8 LC_MEASUREMENT=en_GB.UTF-8' "$CALLS"
  grep -qx 'systemctl --user unset-environment LC_CTYPE LC_COLLATE LC_MESSAGES LC_NAME LC_ADDRESS LC_TELEPHONE LC_IDENTIFICATION' "$CALLS"
  [ "$(LC_ALL=C grep -vE '^(LC_TIME|LC_NUMERIC|LC_MONETARY|LC_MEASUREMENT|LC_PAPER)=' "$REPO_ROOT/tests/unit/session/fixtures/locale.conf" | LC_ALL=C grep -vE '^[[:space:]]*(LC_TIME|LC_NUMERIC|LC_MONETARY|LC_MEASUREMENT|LC_PAPER)=' | md5sum)" = \
    "$(head -n -5 "$HOME/.config/locale.conf" | md5sum)" ]
}

@test "only a regular locale.conf of 64 KiB at most is read: Settings never waits on one" {
  mkdir -p "$HOME/.config"
  conf=$HOME/.config/locale.conf
  system='["en_US.UTF-8","en_US.UTF-8",false]'
  # A FIFO no one writes to, a device that never ends and a link to it, and
  # a file bigger than 64 KiB: each is none, and the system's holds.
  mkfifo "$conf"
  run timeout 10 "$REPO_ROOT/src/cli/bin/nova-locale" --json
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.language.locale, .region.locale, .own]' <<<"$output")" = "$system" ]
  # Nor is one written over: it is not Nova's to replace.
  run timeout 10 "$REPO_ROOT/src/cli/bin/nova-locale" language en_US.UTF-8
  [ "$status" -eq 1 ]
  [[ $output == *"$conf is not a text file of 64 KiB at most; move it away and try again"* ]]
  [ -p "$conf" ]
  rm "$conf"
  ln -s /dev/zero "$conf"
  run timeout 10 "$REPO_ROOT/src/cli/bin/nova-locale" --json
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.language.locale, .region.locale, .own]' <<<"$output")" = "$system" ]
  rm "$conf"
  { echo LANG=it_IT.UTF-8; head -c 65536 /dev/zero | tr '\0' '#'; } >"$conf"
  run timeout 10 "$REPO_ROOT/src/cli/bin/nova-locale" --json
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.language.locale, .region.locale, .own]' <<<"$output")" = "$system" ]
  # With a NUL in it, as 10-nova and nova-launch have it: no file, and not
  # one to write over.
  cp "$REPO_ROOT/tests/unit/session/fixtures/locale-nul.conf" "$conf"
  run locale_ --json
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.language.locale, .region.locale, .own]' <<<"$output")" = "$system" ]
  run locale_ region en_US.UTF-8
  [ "$status" -eq 1 ]
  [[ $output == *"is not a text file of 64 KiB at most"* ]]
  cmp "$conf" "$REPO_ROOT/tests/unit/session/fixtures/locale-nul.conf"
}

@test "with no session to tell, the change is made all the same" {
  printf '#!/bin/bash\nexit 1\n' >"$SCRATCH/bin/systemctl"
  printf '#!/bin/bash\nexit 1\n' >"$SCRATCH/bin/dbus-update-activation-environment"
  run locale_ language en_US.UTF-8
  [ "$status" -eq 0 ]
  [ "$(own)" = LANG=en_US.UTF-8 ]
}

@test "the session's own locale is said beside the one set, for Settings to say a login is due" {
  LANG=en_US.UTF-8 LC_TIME= locale_ language it_IT.UTF-8
  run env LANG=en_US.UTF-8 LC_TIME= "$REPO_ROOT/src/cli/bin/nova-locale" --json
  [ "$(jq -c '[.session, .language.locale]' <<<"$output")" = '[{"language":"en_US.UTF-8","region":"en_US.UTF-8"},"it_IT.UTF-8"]' ]
}

@test "a locale that glibc does not support in UTF-8 is refused, by both halves, before anything is written" {
  local name
  for name in it_IT de_DE de_DE.ISO-8859-1 C.UTF-8 xx_YY.UTF-8 '../../etc/shadow' 'it_IT.UTF-8 UTF-8' '-i' 'it_IT.UTF-8;id' ''; do
    run locale_ language "$name"
    [ "$status" -ne 0 ]
    run apply generate "$name"
    [ "$status" -ne 0 ]
  done
  [ ! -e "$HOME/.config/locale.conf" ]
  fails grep -q localedef "$CALLS"
  [ "$(cat "$NOVA_LOCALE_GEN")" = "$(printf '#de_DE.UTF-8 UTF-8  \n#de_DE ISO-8859-1  \nen_US.UTF-8 UTF-8  \n#it_IT.UTF-8 UTF-8  ')" ]
  run apply
  [ "$status" -eq 2 ]
  run apply generate it_IT.UTF-8 more
  [ "$status" -eq 2 ]
  [ "$output" = "Usage: nova-locale-apply generate <locale>" ]
}

@test "words it does not take say how it is run, and exit 2; --help is its header's" {
  run locale_ language
  [ "$status" -eq 2 ]
  [ "$output" = "Usage: nova-locale language <locale>" ]
  run locale_ list --all
  [ "$status" -eq 2 ]
  run locale_ speak
  [ "$status" -eq 2 ]
  [ "$output" = "nova-locale: no command 'speak'; try nova locale --help" ]
  run locale_ --help
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "Usage: nova-locale [--json | list [--json] | language <locale> | region <locale>]" ]
}

@test "nothing is made while an update installs, nor when localedef makes nothing, and the account keeps its language" {
  touch "$NOVA_PACMAN_LOCK"
  run locale_ language it_IT.UTF-8
  [ "$status" -eq 1 ]
  [[ $output == *"an update is installing"* ]]
  rm "$NOVA_PACMAN_LOCK"
  LOCALEDEF_FAILS=1 LOCALEDEF_STATUS=4 run locale_ language de_DE.UTF-8
  [ "$status" -eq 1 ]
  [[ $output == *"could not make de_DE.UTF-8 (localedef said 4)"* ]]
  [ ! -e "$HOME/.config/locale.conf" ]
  # Warnings alone (1), with the locale made, are a success.
  LOCALEDEF_STATUS=1 run locale_ language de_DE.UTF-8
  [ "$status" -eq 0 ]
  [ "$(own)" = LANG=de_DE.UTF-8 ]
}

@test "nothing is made while a Nova update runs, and none starts while a locale is made" {
  echo "installing linux" >"$NOVA_UPDATE_LOCK"
  exec 7<"$NOVA_UPDATE_LOCK"
  flock 7
  run apply generate it_IT.UTF-8
  exec 7<&-
  [ "$status" -eq 1 ]
  [[ $output == *"an update is installing (installing linux)"* ]]
  fails grep -q localedef "$CALLS"
  # The update's own line is left as it wrote it.
  [ "$(cat "$NOVA_UPDATE_LOCK")" = "installing linux" ]
  # Held while localedef runs, saying what it is for: an update started
  # then waits on it.
  cat >"$SCRATCH/bin/localedef" <<'STUB'
#!/bin/bash
if flock -n "$NOVA_UPDATE_LOCK" true; then echo free >>"$CALLS"; else echo held >>"$CALLS"; fi
cat "$NOVA_UPDATE_LOCK" >>"$CALLS"
echo it_IT.utf8 >>"$MADE"
STUB
  run apply generate it_IT.UTF-8
  [ "$status" -eq 0 ]
  grep -qx held "$CALLS"
  grep -qx "adding a language" "$CALLS"
}

@test "without /etc/locale.gen nothing is written: one made anew would name one locale alone" {
  rm "$NOVA_LOCALE_GEN"
  run apply generate it_IT.UTF-8
  [ "$status" -eq 1 ]
  [[ $output == *"there is no $NOVA_LOCALE_GEN"* ]]
  [ ! -e "$NOVA_LOCALE_GEN" ]
  fails grep -q localedef "$CALLS"
}

@test "a locale made and listed already is left alone" {
  run apply generate en_US.UTF-8
  [ "$status" -eq 0 ]
  fails grep -q localedef "$CALLS"
  [ "$(grep -c '^en_US.UTF-8 UTF-8' "$NOVA_LOCALE_GEN")" -eq 1 ]
}
