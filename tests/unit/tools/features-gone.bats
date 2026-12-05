#!/usr/bin/env bats

# What left Nova, all of each: AirDrop in 1.0.0-rc.15, iPhone notifications
# and carrying your things over on the stick after it. Nothing in the tree names one, in any case, in a file's words or
# in its name, but the places that take it off a computer that had it, their
# tests, and what else is named here with why. A file not listed that names
# one fails, so that it can neither come back half-way nor be left
# half-removed; a listed one that no longer names it fails too, so that the
# list stays as short as it should. Files git ignores (target/, .ai-local/)
# are not read, nor others' words kept as they publish them, which
# .gitattributes marks linguist-vendored (the ad blocker's filter lists),
# nor the wallpaper's golden pictures, which it marks binary.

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

# The check reads the tree through git. Where git cannot (a copy of the
# sources without .git, a checkout git takes for somebody else's), it would
# find nothing and pass without having looked: skipped there, and a failure
# where every test must run (CI's NOVA_STRICT_TESTS).
setup() {
  git -C "$REPO_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1 || needs "a tree git can read"
}

# The files, tracked or new, that name <word> in their words or their name.
OURS=':(exclude,attr:linguist-vendored)'
naming() { # word
  git -C "$REPO_ROOT" grep --untracked -I -il -e "$1" -- "$OURS"
  { git -C "$REPO_ROOT" ls-files -- "$OURS"; git -C "$REPO_ROOT" ls-files --others --exclude-standard -- "$OURS"; } | grep -i -e "$1"
}

# Nothing names <word> but the files listed after it; <what> is what it is.
named_only_in() { # word what file...
  local word=$1 what=$2 path wrong=()
  shift 2
  while IFS= read -r path; do
    [[ " $* " == *" $path "* ]] || wrong+=("$path")
  done < <(naming "$word" | sort -u)
  [ "${#wrong[@]}" -eq 0 ] || { printf 'names %s, which Nova no longer has: %s\n' "$what" "${wrong[@]}"; false; }
}

# Each file listed after <what> still names <word>.
still_named_in() { # word what file...
  local word=$1 what=$2 path stale=()
  shift 2
  for path; do
    grep -qi -e "$word" "$REPO_ROOT/$path" || stale+=("$path")
  done
  [ "${#stale[@]}" -eq 0 ] || { printf 'no longer names %s: take it off the list: %s\n' "$what" "${stale[@]}"; false; }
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
  # And only text kept as it was published is marked so (another line, the
  # golden pictures' binary, leaves nothing out of the pathspec; what it
  # leaves out of git grep is the next test's).
  run awk '!/^#/ && /linguist-vendored/ && $1 != "src/adblock/lists/*.txt"' "$REPO_ROOT/.gitattributes"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "what .gitattributes marks binary, which git grep does not read, is the golden pictures alone" {
  # naming()'s -I passes over a file marked binary or -diff as it does a
  # picture: a mark on any other file would hide what it names (recheck158's
  # F1, a word planted in src/cli/bin/ with "src/cli/bin/* -diff").
  local marked
  marked=$({ git -C "$REPO_ROOT" ls-files -- ':(attr:-diff)'; git -C "$REPO_ROOT" ls-files --others --exclude-standard -- ':(attr:-diff)'; })
  [ -n "$marked" ]
  run grep -v -x 'src/theme/tests/golden/[^/]*\.ppm' <<<"$marked"
  [ -z "$output" ] || { printf 'marked binary, so not read:\n%s\n' "$output"; false; }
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
