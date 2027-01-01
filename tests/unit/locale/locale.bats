#!/usr/bin/env bats

# nova locale and its root half, nova-locale-apply: the language apps use and
# the region's formats, in Nova's own file, and a locale glibc supports made
# ready when none is. glibc's tree, /etc/locale.gen, the archive (`locale
# -a`, localedef) and nova-as-root are the test's own: nothing here touches this
# computer's locales.

load ../test_helper

setup() {
  setup_scratch
  export HOME="$SCRATCH/home" CALLS="$SCRATCH/calls" MADE="$SCRATCH/made"
  export NOVA_I18N="$SCRATCH/i18n" NOVA_LOCALE_GEN="$SCRATCH/locale.gen"
  export NOVA_PACMAN_LOCK="$SCRATCH/db.lck" NOVA_LOCALE_LOCK="$SCRATCH/locale.lock"
  export NOVA_LOCALE_APPLY="$REPO_ROOT/data/locale/nova-locale-apply"
  export LANG=en_US.UTF-8
  unset LC_ALL LC_TIME
  mkdir -p "$HOME" "$NOVA_I18N/locales" "$SCRATCH/bin"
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
  printf 'C\nC.utf8\nPOSIX\nen_US.utf8\n' >"$MADE"
  printf '#!/bin/bash\ncat "$MADE"\n' >"$SCRATCH/bin/locale"
  # It makes the locale, unless told not to, and may warn (1).
  cat >"$SCRATCH/bin/localedef" <<'STUB'
#!/bin/bash
echo "localedef $*" >>"$CALLS"
name=${!#}
[[ -n ${MAKES_NONE:-} ]] || echo "${name/.UTF-8/.utf8}" >>"$MADE"
exit 1
STUB
  printf '#!/bin/bash\necho "nova-as-root $*" >>"$CALLS"\nexec "$@"\n' >"$SCRATCH/bin/nova-as-root"
  printf '#!/bin/bash\necho "dbus $*" >>"$CALLS"\n' >"$SCRATCH/bin/dbus-update-activation-environment"
  chmod +x "$SCRATCH"/bin/*
  : >"$CALLS"
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() { teardown_scratch; }

# A glibc locale's description, as its file has it.
ident() { # name language territory
  printf 'comment_char %%\nLC_IDENTIFICATION\ntitle      "%s locale"\nlanguage   "%s"\nterritory  "%s"\nEND LC_IDENTIFICATION\n\nLC_CTYPE\ncopy "i18n"\nEND LC_CTYPE\n' \
    "$2" "$2" "$3" >"$NOVA_I18N/locales/$1"
}

locale_() { "$REPO_ROOT/src/cli/bin/nova-locale" "$@"; }
apply() { "$NOVA_LOCALE_APPLY" "$@"; }
own() { grep -v '^#' "$HOME/.config/nova/locale.conf"; }

@test "the language and region are the computer's until they are set" {
  run locale_ --json
  [ "$status" -eq 0 ]
  [ "$output" = '{"language":{"locale":"en_US.UTF-8","language":"English","territory":"United States"},"region":{"locale":"en_US.UTF-8","language":"English","territory":"United States"},"session":{"language":"en_US.UTF-8","region":"en_US.UTF-8"}}' ]
  run locale_
  [ "${lines[0]}" = "Language: English (United States)" ]
  [ "${lines[1]}" = "Region: United States" ]
}

@test "the locales to choose from are glibc's UTF-8 ones, named" {
  run locale_ list --json
  [ "$status" -eq 0 ]
  [ "$(jq -c 'map(.locale)' <<<"$output")" = '["de_DE.UTF-8","en_GB.UTF-8","en_US.UTF-8","eo","it_IT.UTF-8","sr_RS@latin"]' ]
  # glibc's "British English" is English, in the United Kingdom.
  [ "$(jq -c '.[1] | [.language, .territory]' <<<"$output")" = '["English","United Kingdom"]' ]
  [ "$(jq -c '.[5] | [.language, .territory]' <<<"$output")" = '["Serbian","Serbia, Latin"]' ]
}

@test "a language is kept in Nova's own file, which no other desktop reads, and the region with it" {
  run locale_ language en_US.UTF-8
  [ "$status" -eq 0 ]
  [ "$output" = "Apps you open from now on are in English (United States); log out to have it everywhere." ]
  [ "$(own | head -n 2)" = "$(printf 'LANG=en_US.UTF-8\nLC_TIME=en_US.UTF-8')" ]
  # Arch's /etc/profile.d/locale.sh reads this one, for every session.
  [ ! -e "$HOME/.config/locale.conf" ]
  fails grep -q nova-as-root "$CALLS"
}

@test "the region sets every format and leaves the language, and the other way round" {
  locale_ language it_IT.UTF-8
  run locale_ region sr_RS@latin
  [ "$status" -eq 0 ]
  [ "$output" = "Apps you open from now on use the formats of Serbia, Latin; log out to have them everywhere." ]
  [ "$(own | grep -c '=sr_RS@latin$')" -eq 9 ]
  locale_ language en_US.UTF-8
  [ "$(locale_ --json | jq -c '[.language.locale, .region.locale, .session.language]')" = '["en_US.UTF-8","sr_RS@latin","en_US.UTF-8"]' ]
  # A variable given to the user's systemd now would outlive the session, and
  # be there in the next desktop.
  fails grep -q ^dbus "$CALLS"
}

@test "a locale that is not there yet is made, and it alone, listed for glibc's updates" {
  run locale_ language it_IT.UTF-8
  [ "$status" -eq 0 ]
  grep -qx "nova-as-root $NOVA_LOCALE_APPLY it_IT.UTF-8" "$CALLS"
  [ "$(grep localedef "$CALLS")" = "localedef -i it_IT -c -f UTF-8 -A /usr/share/locale/locale.alias it_IT.UTF-8" ]
  # Its line out of the comments, the rest as it was.
  [ "$(cat "$NOVA_LOCALE_GEN")" = "$(printf '#de_DE.UTF-8 UTF-8  \n#de_DE ISO-8859-1  \nen_US.UTF-8 UTF-8  \nit_IT.UTF-8 UTF-8  ')" ]
  # One the file has no line for is added at its end.
  apply sr_RS@latin
  [ "$(tail -n 1 "$NOVA_LOCALE_GEN")" = "sr_RS@latin UTF-8" ]
  # Another account that could open the lock could hold it for good.
  [ "$(stat -c %a "$NOVA_LOCALE_LOCK")" = 600 ]
  # A second time, no second line.
  apply sr_RS@latin
  [ "$(grep -c sr_RS "$NOVA_LOCALE_GEN")" -eq 1 ]
}

@test "what is no UTF-8 locale of glibc's is refused, by both halves, before anything is written" {
  local name
  cp "$NOVA_LOCALE_GEN" "$SCRATCH/before"
  for name in de_DE de_DE.ISO-8859-1 C.UTF-8 xx_YY.UTF-8 ../../etc/shadow 'it_IT.UTF-8 UTF-8' -i 'it_IT.UTF-8;id' enXUS.UTF-8 ''; do
    run locale_ language "$name"
    [ "$status" -ne 0 ]
    run apply "$name"
    [ "$status" -ne 0 ]
  done
  [ ! -e "$HOME/.config/nova/locale.conf" ]
  fails grep -q localedef "$CALLS"
  cmp "$NOVA_LOCALE_GEN" "$SCRATCH/before"
}

@test "nothing is set while an update installs, nor when the locale cannot be made" {
  touch "$NOVA_PACMAN_LOCK"
  run locale_ language it_IT.UTF-8
  [ "$status" -eq 1 ]
  [[ $output == *"an update is installing"* ]]
  mv "$NOVA_PACMAN_LOCK" "$SCRATCH/done"
  MAKES_NONE=1 run locale_ language de_DE.UTF-8
  [ "$status" -eq 1 ]
  [[ $output == *"could not make de_DE.UTF-8"* ]]
  [ ! -e "$HOME/.config/nova/locale.conf" ]
}

@test "words it does not take say how it is run, and exit 2" {
  local words
  for words in language "list --all" speak; do
    # shellcheck disable=SC2086 # the words
    run locale_ $words
    [ "$status" -eq 2 ]
    [[ $output == *"nova locale --help" ]]
  done
}
