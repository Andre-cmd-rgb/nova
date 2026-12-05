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

# The screensaver, by its word, written whole, apart or with a hyphen. The
# freedesktop interface of that name stays: apps keep the screen awake
# through org.freedesktop.ScreenSaver, which nova-sessiond serves, so the
# name as that interface and its object paths spell it (.ScreenSaver,
# /ScreenSaver) does not count.
SAVER_WORD='screen[ -]*saver'
SAVER_INTERFACE='[./]ScreenSaver'
SAVER=(
  src/cli/retired                    # ttfx, which its effects once needed, which nova update may remove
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
# With --besides <pattern> (grep -E), what matches it on a line is taken out
# of the line before <word> is looked for in what is left.
OURS=':(exclude,attr:linguist-vendored)'
naming() { # [--besides pattern] word
  local besides=''
  [[ $1 != --besides ]] || { besides=$2; shift 2; }
  if [[ -z $besides ]]; then
    git -C "$REPO_ROOT" grep --untracked -I -il -e "$1" -- "$OURS"
  else
    git -C "$REPO_ROOT" grep --untracked -I -i -n -e "$1" -- "$OURS" |
      sed -E "s#$besides##g" | grep -i -e "$1" | cut -d: -f1
  fi
  { git -C "$REPO_ROOT" ls-files -- "$OURS"; git -C "$REPO_ROOT" ls-files --others --exclude-standard -- "$OURS"; } | grep -i -e "$1"
}

# Nothing names <word> but the files listed after it; <what> is what it is.
named_only_in() { # [--besides pattern] word what file...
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
still_named_in() { # [--besides pattern] word what file...
  local besides='' path stale=()
  [[ $1 != --besides ]] || { besides=$2; shift 2; }
  local word=$1 what=$2
  shift 2
  for path; do
    if [[ -z $besides ]]; then
      grep -qi -e "$word" "$REPO_ROOT/$path" || stale+=("$path")
    else
      sed -E "s#$besides##g" "$REPO_ROOT/$path" | grep -qi -e "$word" || stale+=("$path")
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
  # And only text kept as it was published is marked.
  run grep -v -e '^#' -e '^$' -e '^src/adblock/lists/\*\.txt ' "$REPO_ROOT/.gitattributes"
  [ "$status" -eq 1 ]
}

# naming reads with git grep -I, which takes a file marked -diff or binary,
# by a .gitattributes in any folder, for binary and reads none of its words
# (recheck158 hid AirDrop in one so marked). Only the golden pictures may
# be; make check-conflicts holds the same.
@test "no file but the golden pictures is marked -diff or binary, which naming would not read" {
  local marked
  marked=$(
    set -o pipefail
    git -C "$REPO_ROOT" ls-files -z --cached --others --exclude-standard |
      git -C "$REPO_ROOT" check-attr -z --stdin diff binary | tr '\0' '\n' | paste - - - |
      awk -F '\t' '(($2 == "diff" && $3 == "unset") || ($2 == "binary" && $3 == "set")) && $1 !~ /^src\/theme\/tests\/golden\/[^\/]*\.ppm$/ && !seen[$1]++ { print $1 }'
  )
  [ -z "$marked" ] || { printf 'marked -diff or binary, which naming does not read: %s\n' "$marked"; false; }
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

@test "nothing in the tree names the screensaver but ttfx's retirement and the tests that an older setting of it is ignored" {
  named_only_in --besides "$SAVER_INTERFACE" "$SAVER_WORD" "the screensaver (its freedesktop interface aside)" "${SAVER[@]}"
}

@test "each place allowed to name the screensaver still does" {
  still_named_in --besides "$SAVER_INTERFACE" "$SAVER_WORD" "the screensaver" "${SAVER[@]}"
}

# Whether <line> names the screensaver, as the check reads a line.
saver_in() { sed -E "s#$SAVER_INTERFACE##g" <<<"$1" | grep -qi -e "$SAVER_WORD"; }

@test "the screensaver check sees it however it is written, and leaves the freedesktop interface alone" {
  local line
  # Counted: written whole, apart, with a hyphen, in any case, beside the interface.
  for line in 'nova-screensaver auto' 'a Screen Saver' 'the screen-saver' 'SCREENSAVER AFTER' \
    'org.freedesktop.ScreenSaver and the screensaver'; do
    saver_in "$line"
  done
  # Not: the interface, and its object paths.
  for line in 'org.freedesktop.ScreenSaver' '/org/freedesktop/ScreenSaver' '"/ScreenSaver"' \
    'gdbus call --dest org.freedesktop.ScreenSaver --object-path /org/freedesktop/ScreenSaver'; do
    fails saver_in "$line"
  done
}
