#!/usr/bin/env bats

# What left Nova, all of each: AirDrop in 1.0.0-rc.15, iPhone notifications
# and carrying your things over on the stick after it, and the screensaver
# after rc.17. Nothing in the tree names one, in any case, in a file's words or
# in its name, but the places that take it off a computer that had it, their
# tests, and what else is named here with why. A file not listed that names
# one fails, so that it can neither come back half-way nor be left
# half-removed; a listed one that no longer names it fails too, so that the
# list stays as short as it should. Files git ignores (target/, .ai-local/)
# are not read, nor others' words kept as they publish them, which
# .gitattributes marks linguist-vendored (the ad blocker's filter lists).

load ../test_helper

AIRDROP=(
  packaging/nova/nova.install             # stops its units on an update from a release that had it, and removes what it kept
  tests/unit/tools/package-scriptlet.bats # that, tested
  src/cli/bin/nova-doctor                 # keeps its lines, of the starts before the update, out of a bug report
  tests/unit/cli/doctor.bats              # that, tested
  src/shell/services/Layout.js            # drops its plugin from an older shell.json as the shell reads it
  src/cli/bin/nova-shell-config           # and as the CLI reads it
  tests/qml/shell-json-test.qml           # the shell's side, tested
  tests/unit/cli/bar.bats                 # the CLI's side, tested, and the two lists held equal
  src/shell/plugins/menu/MenuModel.js     # drops its entries from an older menu.jsonc as the menu reads it
  tests/qml/menu-test.qml                 # that, tested
  src/cli/retired                         # the packages it alone needed, which nova update may remove, and why
  tests/unit/tools/features-gone.bats     # this check
)

# The word is the phone's too: what names an iPhone for something else is
# listed as well.
IPHONE=(
  packaging/nova/nova.install             # removes each account's link to its service on an update from a release that had it
  tests/unit/tools/package-scriptlet.bats # that, tested
  src/cli/bin/nova-doctor                 # keeps its lines, of the starts before the update, out of a bug report
  tests/unit/cli/doctor.bats              # that, tested
  packaging/nova/PKGBUILD                 # an iPhone's files in Files (gvfs-afc) and its photos in Quick Look (libheif)
  src/dictation/src/tidy.rs               # dictation writes "iPhone" as Apple does
  tests/unit/tools/features-gone.bats     # this check
)

# Carrying your things over: by its own names, as "carry" is a plain word
# (a stick to carry around) that stays.
CARRY_NAMES='nova-carry\|NOVA-DATA\|install-carry\|stage_carry\|restore_carry\|CARRY_DECLINED\|UI_NOTES'
CARRY=(
  tests/unit/tools/features-gone.bats # this check
)

# The screensaver, by its word, written whole, apart, with a hyphen or an
# underscore. The freedesktop interface of that name stays: apps keep the
# screen awake through org.freedesktop.ScreenSaver, which nova-sessiond
# serves, and the desktop portal's Inhibit reports screensaver-active. So
# SAVER_BESIDES, a sed -E program, takes out of each line the interface's
# name, its object paths (/org/freedesktop/ScreenSaver, "/ScreenSaver") and
# the portal's key; and, in nova-sessiond (src/session/daemon/) and the docs
# alone, the interface named in a sentence ("the ScreenSaver's cookie"):
# ScreenSaver as one word, written so, that is not part of a name
# (nova.ScreenSaver, ScreenSaver.qml, plugins/ScreenSaver/). Anywhere else
# that word is counted, as a Settings label (text: "ScreenSaver") would be.
# It reads a line as git grep -n gives it: path:number:text.
SAVER_WORD='screen[ _-]*saver'
SAVER_BESIDES='s#org\.freedesktop\.ScreenSaver|/org/freedesktop/ScreenSaver|screensaver-active##g
:p
s#(^|[^[:alnum:]_./-])/ScreenSaver($|[^[:alnum:]_./])#\1\2#
tp
\#^(src/session/daemon/|docs/)[^:]*:[0-9]+:#{
:a
s#(^|[^[:alnum:]_./-])ScreenSaver($|[^.[:alnum:]_]|\.($|[^[:alnum:]_]))#\1\2#
ta
}'
SAVER=(
  src/cli/retired                    # ttfx, which its effects once needed, which nova update may remove
  src/cli/bin/nova-session-settle    # stops its terminals, should the update come while they show
  tests/unit/cli/session-settle.bats # that, tested
  src/shell/services/Layout.js       # drops its wait, idle.screensaver, from an older shell.json as the shell reads it
  src/cli/bin/nova-shell-config      # and as the CLI reads it
  tests/qml/shell-json-test.qml      # the shell's side, tested
  tests/unit/cli/bar.bats            # the CLI's side, tested, and the two lists held equal
  tests/unit/cli/settings.bats       # an older shell.json's idle.screensaver, read without a word and ignored
  tests/qml/idle-service-test.qml    # that, for the idle service: nothing before the lock
  tests/qml/lock-screen-off-test.qml # and for the lock's time to dark
  tests/unit/tools/features-gone.bats # this check
)

# The check reads the tree through git. Where git cannot (a copy of the
# sources without .git, a checkout git takes for somebody else's), it would
# find nothing and pass without having looked: skipped there, and a failure
# where every test must run (CI's NOVA_STRICT_TESTS).
setup() {
  git -C "$REPO_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1 || needs "a tree git can read"
}

# The files, tracked or new, that name <word> in their words or their name.
# With --besides <program>, a sed -E program, each line is run through it
# before <word> is looked for in what is left.
# Those git takes for binary are read as well (no -I, and --text where the
# lines are read): a file with a NUL byte in it, or one a .gitattributes
# marks -diff or binary, or whose diff driver is binary in git's config,
# could hide a name from -I.
OURS=':(exclude,attr:linguist-vendored)'
naming() { # [--besides program] word
  local besides=''
  [[ $1 != --besides ]] || { besides=$2; shift 2; }
  if [[ -z $besides ]]; then
    git -C "$REPO_ROOT" grep --untracked -il -e "$1" -- "$OURS"
  else
    git -C "$REPO_ROOT" grep --untracked --text -i -n -e "$1" -- "$OURS" |
      sed -E "$besides" | grep -a -i -e "$1" | cut -d: -f1
  fi
  { git -C "$REPO_ROOT" ls-files -- "$OURS"; git -C "$REPO_ROOT" ls-files --others --exclude-standard -- "$OURS"; } | grep -i -e "$1"
}

# The files, tracked or new, that a .gitattributes in any folder marks
# linguist-vendored, but the filter lists (src/adblock/lists/*.txt), as git
# check-attr reads them: records of path, attribute and value, each ended
# by a NUL (a path may hold a newline).
vendored_but_lists() (
  set -o pipefail
  { git -C "$REPO_ROOT" ls-files -z && git -C "$REPO_ROOT" ls-files -z --others --exclude-standard; } |
    git -C "$REPO_ROOT" check-attr -z --stdin linguist-vendored |
    awk 'BEGIN { RS = "\0" } NR % 3 == 1 { path = $0 } NR % 3 == 0 && $0 == "set" && path !~ /^src\/adblock\/lists\/[^\/]*\.txt$/ { print path }'
)

# Nothing names <word> but the files listed after it; <what> is what it is.
named_only_in() { # [--besides program] word what file...
  local besides=() path wrong=()
  [[ $1 != --besides ]] || { besides=("$1" "$2"); shift 2; }
  local word=$1 what=$2
  shift 2
  while IFS= read -r path; do
    [[ " $* " == *" $path "* ]] || wrong+=("$path")
  done < <(naming "${besides[@]}" "$word" | sort -u)
  [ "${#wrong[@]}" -eq 0 ] || { echo "names $what, which Nova no longer has: ${wrong[*]}"; false; }
}

# Each file listed after <what> still names <word>.
still_named_in() { # [--besides program] word what file...
  local besides='' path stale=()
  [[ $1 != --besides ]] || { besides=$2; shift 2; }
  local word=$1 what=$2
  shift 2
  for path; do
    if [[ -z $besides ]]; then
      grep -qi -e "$word" "$REPO_ROOT/$path" || stale+=("$path")
    else
      sed -E "$besides" "$REPO_ROOT/$path" | grep -qi -e "$word" || stale+=("$path")
    fi
  done
  [ "${#stale[@]}" -eq 0 ] || { echo "no longer names $what: take it off the list: ${stale[*]}"; false; }
}

@test "nothing in the tree names AirDrop but the places that take it off a computer that had it" {
  named_only_in airdrop AirDrop "${AIRDROP[@]}"
}

@test "what .gitattributes marks as others' words is not read, and nothing else is left out" {
  # The pathspec leaves out the files so marked, and only them: what it
  # reads and what is marked add up to the whole tree.
  local vendored
  vendored=$(git -C "$REPO_ROOT" ls-files -- ':(attr:linguist-vendored)')
  [ -n "$vendored" ]
  [ "$(git -C "$REPO_ROOT" ls-files | wc -l)" -eq "$(($(git -C "$REPO_ROOT" ls-files -- "$OURS" | wc -l) + $(wc -l <<<"$vendored")))" ]
  # And only text kept as it was published is marked, by a .gitattributes
  # in any folder.
  run vendored_but_lists
  [ "$status" -eq 0 ]
  [ -z "$output" ] || { printf 'marked linguist-vendored, but not a filter list: %s\n' "${lines[@]}"; false; }
}

# A .gitattributes in a folder marks a file as others' words as the top one
# does: review180 hid AirDrop so, past a check of the top one alone.
@test "a file not a filter list that a folder's .gitattributes marks as others' words is found, as one the top one marks is" {
  local repo=$BATS_TEST_TMPDIR/repo
  mkdir -p "$repo/src/cli/bin" "$repo/src/adblock/lists" "$repo/docs"
  git -C "$repo" init -q
  printf 'a list\n' >"$repo/src/adblock/lists/easy.txt"
  printf 'AirDrop\n' >"$repo/src/cli/bin/nova-input"
  printf 'notes\n' >"$repo/docs/notes.md"
  printf 'src/adblock/lists/*.txt linguist-vendored\ndocs/notes.md linguist-vendored\n' >"$repo/.gitattributes"
  printf 'nova-* linguist-vendored\n' >"$repo/src/cli/bin/.gitattributes"
  git -C "$repo" add -A
  printf 'AirDrop\n' >"$repo/src/cli/bin/nova-new"
  REPO_ROOT=$repo run vendored_but_lists
  [ "$status" -eq 0 ]
  [ "$output" = "docs/notes.md
src/cli/bin/nova-input
src/cli/bin/nova-new" ]
}

# What git takes for binary is read for a name too.
@test "a name in a file git takes for binary is found: one with a NUL byte, one marked -diff, one whose diff driver is binary" {
  local repo=$BATS_TEST_TMPDIR/repo
  mkdir -p "$repo"
  git -C "$repo" init -q
  printf 'AirDrop\0\n' >"$repo/nul.dat"
  printf 'airdrop\n' >"$repo/marked.txt"
  printf 'airDrop\n' >"$repo/driven.txt"
  printf 'marked.txt -diff\ndriven.txt diff=hex\n' >"$repo/.gitattributes"
  git -C "$repo" config diff.hex.binary true
  git -C "$repo" add -A
  REPO_ROOT=$repo run naming airdrop
  [ "$(sort <<<"$output")" = "driven.txt
marked.txt
nul.dat" ]
}

@test "each place allowed to name AirDrop still does" {
  still_named_in airdrop AirDrop "${AIRDROP[@]}"
}

@test "nothing in the tree names the iPhone but the places that take its notifications off a computer that had them, and the phone's other uses" {
  named_only_in iphone "the iPhone (iPhone notifications, or a use to list here with why)" "${IPHONE[@]}"
}

@test "each place allowed to name the iPhone still does" {
  still_named_in iphone "the iPhone" "${IPHONE[@]}"
}

@test "nothing in the tree names carrying your things over, by its own names" {
  named_only_in "$CARRY_NAMES" "carrying your things over" "${CARRY[@]}"
  still_named_in "$CARRY_NAMES" "carrying your things over" "${CARRY[@]}"
}

@test "nothing in the tree names the screensaver but the places that take it off a computer that had it, and the tests that an older setting of it is ignored" {
  named_only_in --besides "$SAVER_BESIDES" "$SAVER_WORD" "the screensaver (its freedesktop interface aside)" "${SAVER[@]}"
}

@test "each place allowed to name the screensaver still does" {
  still_named_in --besides "$SAVER_BESIDES" "$SAVER_WORD" "the screensaver" "${SAVER[@]}"
}

# Whether <line> of <file> names the screensaver, as the check reads it.
saver_in() { sed -E "$SAVER_BESIDES" <<<"$1:1:$2" | grep -qi -e "$SAVER_WORD"; }

@test "the screensaver check sees it however it is written, and leaves the freedesktop interface alone" {
  local file line
  # Counted, in any file: written whole, apart, with a hyphen or an
  # underscore, in any case, beside the interface; and ScreenSaver as part
  # of a name.
  for file in src/shell/plugins/settings/Panel.qml src/session/daemon/src/idle.rs docs/ARCHITECTURE.md; do
    for line in 'nova-screensaver auto' 'a Screen Saver' 'the screen-saver' 'SCREENSAVER AFTER' \
      'screen_saver = true' 'SCREEN_SAVER' 'org.freedesktop.ScreenSaver and the screensaver' \
      'import qs.nova.ScreenSaver' 'plugins/./ScreenSaver.qml' 'ScreenSaver.qml' 'plugins/ScreenSaver/Service.qml' \
      'nova-ScreenSaver' 'the ScreenSaver ScreenSaverView' 'see /ScreenSaver.qml'; do
      saver_in "$file" "$line"
    done
  done
  # Counted outside nova-sessiond and the docs: ScreenSaver as a word of
  # its own, a Settings label's above all.
  for file in src/shell/plugins/settings/Panel.qml src/cli/bin/nova-settings tests/unit/cli/settings.bats src/session/README.md; do
    for line in 'text: "ScreenSaver"' 'keeps the screen awake through the ScreenSaver.' \
      "/// The ScreenSaver's cookie, for idle."; do
      saver_in "$file" "$line"
    done
  done
  # Not, in any file: the interface, its object paths and its method calls,
  # and the portal's key.
  for file in src/shell/plugins/settings/Panel.qml src/session/daemon/src/inhibit.rs docs/ARCHITECTURE.md; do
    for line in 'org.freedesktop.ScreenSaver' '/org/freedesktop/ScreenSaver' '"/ScreenSaver"' '"/ScreenSaver", "/ScreenSaver"' \
      'gdbus call --dest org.freedesktop.ScreenSaver --object-path /ScreenSaver --method org.freedesktop.ScreenSaver.GetActive' \
      '("screensaver-active", Value::Bool(self.locked)),' '.get("screensaver-active")'; do
      fails saver_in "$file" "$line"
    done
  done
  # Not, in nova-sessiond and the docs: the interface in a sentence, at its
  # end too, twice on a line.
  for file in src/session/daemon/src/inhibit.rs docs/ARCHITECTURE.md; do
    for line in "/// The ScreenSaver's cookie, for idle." 'wait_until("the portal and the ScreenSaver on the bus", || {' \
      'keeps the screen awake through the ScreenSaver.' 'the ScreenSaver, and the ScreenSaver again'; do
      fails saver_in "$file" "$line"
    done
  done
}
