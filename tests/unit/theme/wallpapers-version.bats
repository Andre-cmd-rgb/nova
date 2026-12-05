#!/usr/bin/env bats

# nova-wallpapers' version comes from the commits to what the pictures are
# drawn from (theme/wallpapers/version, whose --paths lists them), so that an
# update downloads them only when they change; nova asks for at least that
# version. A module the drawing uses but the list leaves out would change the
# pictures with no new version, and release.yml, which caches the package on
# its version, would ship the old ones.

load ../test_helper

VERSION=$REPO_ROOT/theme/wallpapers/version

teardown() { [[ -z ${SCRATCH:-} ]] || teardown_scratch; }

# The modules a Rust file names, a "<how> <name>" line each: crate::a,
# self::a, super::a (up1; super::super::a is up2), the names of a group (use
# crate::{a::b, c}), and a submodule of its own (mod a;). Comments are left
# out, // and /* */, nested, and so are strings ("", r#""#, b"") and
# characters ('"'), so that neither a /* in a string nor a " in a comment
# hides what comes after; a /* or a string that never closes fails, naming
# the file. A use may span lines; crate:: is a word of its own (not
# my_crate::); a raw name (r#type) is the module type. Read as UTF-8, so
# that a character such as 'é' is one.
references() { # file
  local found
  found=$(LC_ALL=C.UTF-8 awk -v file="$1" '
    function fail(why) { printf "%s: %s\n", file, why > "/dev/stderr"; exit 1 }
    { text = text $0 "\n" }
    END {
      # Comments out, each a space: from // to the line end, and /* to its
      # */, nested as Rust nests them. Strings and characters are passed
      # over whole, and left empty: what is in them names no module.
      clean = ""; rest = text
      while (match(rest, /[\/"\x27]/)) {
        clean = clean substr(rest, 1, RSTART - 1)
        rest = substr(rest, RSTART)
        c = substr(rest, 1, 1); second = substr(rest, 2, 1)
        if (c == "/" && second == "/") {
          clean = clean " "
          end = index(rest, "\n")
          rest = end ? substr(rest, end) : ""
        } else if (c == "/" && second == "*") {
          clean = clean " "
          rest = substr(rest, 3)
          for (depth = 1; depth > 0;) {
            opens = index(rest, "/*"); closes = index(rest, "*/")
            if (!closes) fail("a /* comment that never closes")
            if (opens && opens < closes) { depth++; rest = substr(rest, opens + 2) }
            else { depth--; rest = substr(rest, closes + 2) }
          }
        } else if (c == "/") {
          clean = clean c
          rest = substr(rest, 2)
        } else if (c == "\"") {
          # A raw string (r"", br#""#, cr##""##): r, its #s just before,
          # and no escapes; it ends at a " with as many #s after.
          tail = length(clean) > 64 ? substr(clean, length(clean) - 64) : " " clean
          if (match(tail, /[^A-Za-z0-9_][bc]?r#*$/)) {
            hashes = substr(tail, RSTART)
            sub(/^[^#]*/, "", hashes)
            end = index(substr(rest, 2), "\"" hashes)
            if (!end) fail("a raw string that never closes")
            rest = substr(rest, 1 + end + 1 + length(hashes))
          } else {
            for (at = 2;; at += 2) {
              if (!match(substr(rest, at), /[\\"]/)) fail("a string that never closes")
              at += RSTART - 1
              if (substr(rest, at, 1) == "\"") break
            }
            rest = substr(rest, at + 1)
          }
          clean = clean "\"\""
        } else if (second == "\\") {
          # A character escaped (a quote, a backslash, \n, \u{e9}): it ends
          # at the next quote after the character escaped.
          end = index(substr(rest, 4), "\x27")
          if (!end) fail("a character that never closes")
          rest = substr(rest, 4 + end)
          clean = clean "\x27 \x27"
        } else if (substr(rest, 3, 1) == "\x27") {
          # A character, one of any kind: a quote or a slash too.
          rest = substr(rest, 4)
          clean = clean "\x27 \x27"
        } else {
          # A lifetime or a label, its name after the quote.
          clean = clean c
          rest = substr(rest, 2)
        }
      }
      text = clean rest
      gsub(/\n/, " ", text)
      rest = text
      while (match(rest, /(^|[^A-Za-z0-9_#])(crate|self|super)::/)) {
        how = substr(rest, RSTART, RLENGTH - 2)
        sub(/^[^a-z]/, "", how)
        rest = substr(rest, RSTART + RLENGTH)
        if (how == "super") {
          for (up = 1; substr(rest, 1, 7) == "super::"; up++) rest = substr(rest, 8)
          how = "up" up
        }
        if (substr(rest, 1, 1) != "{") {
          if (match(rest, /^(r#)?[A-Za-z_][A-Za-z0-9_]*/)) print how, raw(substr(rest, 1, RLENGTH))
          continue
        }
        # A group: the first name of each part at its own depth.
        depth = 0; name = ""; want = 1
        for (i = 1; i <= length(rest); i++) {
          c = substr(rest, i, 1)
          if (c == "{") { if (++depth == 1) continue }
          if (c == "}" && --depth == 0) break
          if (depth != 1) continue
          if (c == ",") { if (want && name != "") print how, raw(name); want = 1; name = ""; continue }
          if (!want) continue
          if (c ~ /[A-Za-z0-9_#]/) name = name c
          else if (name != "") { print how, raw(name); want = 0; name = "" }
        }
        if (name != "") print how, raw(name)
        rest = substr(rest, i + 1)
      }
      rest = text
      while (match(rest, /(^|[^A-Za-z0-9_#])mod[ \t]+(r#)?[A-Za-z_][A-Za-z0-9_]*[ \t]*;/)) {
        found = substr(rest, RSTART, RLENGTH)
        sub(/^[^m]*mod[ \t]+/, "", found); sub(/[ \t]*;$/, "", found)
        print "mod", raw(found)
        rest = substr(rest, RSTART + RLENGTH)
      }
    }
    function raw(name) { sub(/^r#/, "", name); return name }' "$1") || return 1
  [[ -z $found ]] || grep -vE ' (self|crate)$' <<<"$found" || true
}

# The file of a module (wallpaper, or a submodule: wallpaper/inner).
module_file() { # src module
  if [[ -f $1/$2.rs ]]; then echo "$2.rs"; elif [[ -f $1/$2/mod.rs ]]; then echo "$2/mod.rs"; else return 1; fi
}

# Every file the module draws with, its own first, as paths under src. A
# crate:: name or a mod that is no module file of its own (an item of
# main.rs) fails: it cannot be followed.
modules_of() { # src module
  local src=$1 todo=("$2") seen=" " module file names how name target parent up
  while ((${#todo[@]})); do
    module=${todo[0]} todo=("${todo[@]:1}")
    [[ $seen == *" $module "* ]] && continue
    seen+="$module "
    file=$(module_file "$src" "$module") || { echo "$module: no such module" >&2 && return 1; }
    echo "$file"
    names=$(references "$src/$file") || return 1
    while read -r how name; do
      [[ -n $how ]] || continue
      case $how in
        crate) target=$name ;;
        self | mod) target=$module/$name ;;
        up*)
          # super:: from a module at the top is the crate's root.
          parent=$module
          for ((up = ${how#up}; up > 0; up--)); do
            [[ $parent == */* ]] && parent=${parent%/*} || parent=
          done
          target=${parent:+$parent/}$name
          ;;
      esac
      if module_file "$src" "$target" >/dev/null; then
        todo+=("$target")
      elif [[ $how == crate || $how == mod ]]; then
        echo "$file: $how $name is no module file, which this cannot follow" >&2 && return 1
      fi
    done <<<"$names"
  done
}

# A src folder of the test's own: <name> <text> pairs.
fixture() {
  setup_scratch
  mkdir -p "$SCRATCH/src"
  while (($#)); do
    mkdir -p "$(dirname "$SCRATCH/src/$1")"
    printf '%s\n' "$2" >"$SCRATCH/src/$1"
    shift 2
  done
}

@test "the modules followed: crate:: paths and groups, super:: and mod, over lines, comments left out" {
  fixture \
    wallpaper.rs $'use std::fs;\nuse crate::{fsutil::write_atomic, image};\nuse super::color;\nuse crate::{\n    palette::{Palette, Rgb},\n    error,\n};\nmod inner;\n// crate::commented\nfn f() { crate::paths::home(); }\n#[cfg(test)]\nmod tests {\n    use super::*;\n}' \
    fsutil.rs 'use crate::error::Result;' \
    image.rs '' color.rs '' palette.rs 'use super::color::Oklch;' error.rs '' paths.rs '' commented.rs '' \
    shade.rs '' wallpaper/inner.rs $'use super::super::shade;\nuse super::Look;'
  run modules_of "$SCRATCH/src" wallpaper
  [ "$status" -eq 0 ]
  [ "$(LC_ALL=C sort <<<"$output" | tr '\n' ' ')" = "color.rs error.rs fsutil.rs image.rs palette.rs paths.rs shade.rs wallpaper.rs wallpaper/inner.rs " ]
}

@test "a group's names each followed, those before a comma too" {
  fixture \
    wallpaper.rs 'use crate::{image, color};' \
    image.rs 'use super::{shade,fsutil};' \
    color.rs '' shade.rs '' fsutil.rs ''
  run modules_of "$SCRATCH/src" wallpaper
  [ "$status" -eq 0 ]
  [ "$(LC_ALL=C sort <<<"$output" | tr '\n' ' ')" = "color.rs fsutil.rs image.rs shade.rs wallpaper.rs " ]
}

@test "block comments, nested, are left out; crate:: inside a word is none; a raw name is its module" {
  fixture \
    wallpaper.rs $'/* crate::blocked /* nested crate::deeper */ still crate::inside */\nuse crate::{a};\nfn f() { my_crate::x(); notself::y(); }\nuse crate::r#type;\nuse crate::{r#loop, b};\nmod r#match;\n// see https://example.com/ /* crate::fine\nuse crate::c; // a /* in a line comment opens nothing' \
    a.rs '' b.rs '' c.rs '' type.rs '' loop.rs '' wallpaper/match.rs '' blocked.rs '' deeper.rs '' inside.rs '' fine.rs '' x.rs ''
  run modules_of "$SCRATCH/src" wallpaper
  [ "$status" -eq 0 ]
  [ "$(LC_ALL=C sort <<<"$output" | tr '\n' ' ')" = "a.rs b.rs c.rs loop.rs type.rs wallpaper.rs wallpaper/match.rs " ]
}

@test "strings and characters are passed over: a /* or // in one hides nothing, and a crate:: in one is none" {
  fixture \
    wallpaper.rs $'fn f(d: &str) -> String { format!("{}/*.ppm", d) }\nuse crate::shade;\nconst A: &str = "crate::fake // \\" a quote inside";\nuse crate::after_string;\nconst Q: char = \'"\';\nuse crate::after_quote;\nconst S: char = \'/\'; const E: char = \'\\\'\'; const U: char = \'é\';\nuse crate::after_chars;\nfn g<\'a>(x: &\'a str) -> &\'a str { \'outer: loop { break \'outer x; } }\nuse crate::after_lifetimes;\nconst R: &str = r#"a "/*" crate::raw "#;\nconst B: &[u8] = br"/*";\nuse crate::after_raw;' \
    shade.rs '' after_string.rs '' after_quote.rs '' after_chars.rs '' after_lifetimes.rs '' after_raw.rs '' fake.rs '' raw.rs ''
  run modules_of "$SCRATCH/src" wallpaper
  [ "$status" -eq 0 ]
  [ "$(LC_ALL=C sort <<<"$output" | tr '\n' ' ')" = "after_chars.rs after_lifetimes.rs after_quote.rs after_raw.rs after_string.rs shade.rs wallpaper.rs " ]
}

@test "a /* comment, a string or a raw string that never closes fails, naming the file" {
  local text why
  for text in $'use crate::a;\n/* open /* nested */\nuse crate::b;' $'use crate::a;\nconst S: &str = "open\\";\nuse crate::b;' $'use crate::a;\nconst R: &str = r##"open"#";'; do
    fixture wallpaper.rs "$text" a.rs '' b.rs ''
    run modules_of "$SCRATCH/src" wallpaper
    [ "$status" -eq 1 ]
    case $text in
      *'/* open'*) why="a /* comment that never closes" ;;
      *'r#'*) why="a raw string that never closes" ;;
      *) why="a string that never closes" ;;
    esac
    [[ $output == *"wallpaper.rs: $why"* ]]
    teardown_scratch
  done
}

@test "a crate:: name that is no module of its own fails, naming it" {
  fixture wallpaper.rs 'use crate::USAGE;'
  run modules_of "$SCRATCH/src" wallpaper
  [ "$status" -eq 1 ]
  [[ $output == *"wallpaper.rs: crate USAGE is no module file"* ]]
}

@test "nova-wallpapers' version follows every module the drawing uses" {
  local listed file missing=()
  listed=" $("$VERSION" --paths | tr '\n' ' ') "
  run modules_of "$REPO_ROOT/src/theme/src" wallpaper
  [ "$status" -eq 0 ]
  grep -qx palette.rs <<<"$output"
  for file in $output; do
    [[ $listed == *" src/theme/src/$file "* || $listed == *" src/theme/src/${file%%/*} "* ]] || missing+=("src/theme/src/$file")
  done
  [ "${#missing[@]}" -eq 0 ] || { echo "draw the wallpapers but are not in theme/wallpapers/version's FROM: ${missing[*]}" >&2; false; }
}

@test "every path theme/wallpapers/version lists is there" {
  local path
  while read -r path; do
    [ -e "$REPO_ROOT/$path" ] || { echo "$path: not in the repository" >&2 && return 1; }
  done < <("$VERSION" --paths)
}

@test "the release builds nova-wallpapers again for a new version, and nova asks for it" {
  local release=$REPO_ROOT/.github/workflows/release.yml
  grep -q 'echo "version=$(theme/wallpapers/version)" >>"$GITHUB_OUTPUT"' "$release"
  grep -q 'key: nova-wallpapers-${{ steps.wallpapers.outputs.version }}$' "$release"
  grep -q 'tools/build-package packaging/nova-wallpapers out/wallpapers' "$release"
  grep -qx '  nova/theme/wallpapers/version' "$REPO_ROOT/packaging/nova-wallpapers/PKGBUILD"
}

@test "nova depends on nova-wallpapers at least as new as its own commit's" {
  setup_scratch
  ln -s "$REPO_ROOT" "$SCRATCH/nova"
  # shellcheck disable=SC2016 # expanded in the PKGBUILD's shell
  run bash -c 'cd "$1" && source "$2" && pinned=$(_depends_pinned nova) && mapfile -t depends <<<"$pinned" && printf "%s\n" "${depends[@]}"' \
    _ "$SCRATCH" "$REPO_ROOT/packaging/nova/PKGBUILD"
  [ "$status" -eq 0 ]
  [[ $'\n'$output$'\n' == *$'\nnova-wallpapers>='"$("$VERSION")"$'\n'* ]]
  # The rest as they were.
  [ "$(grep -c . <<<"$output")" -gt 50 ]
  grep -q '^  pinned=$(_depends_pinned nova) || return 1$' "$REPO_ROOT/packaging/nova/PKGBUILD"
}

# The script in a repository of the test's own, as it is run from a
# checkout: theme/wallpapers/version there.
version_of() { # repository
  "$1/theme/wallpapers/version"
}

commit() { # repository file
  echo "$RANDOM$RANDOM" >>"$1/$2"
  git -C "$1" add -A
  GIT_COMMITTER_DATE=2026-12-04T10:00:00Z GIT_AUTHOR_DATE=2026-12-04T10:00:00Z \
    git -C "$1" -c user.name=test -c user.email=test@example.org commit -q -m "$2"
}

@test "two commits to the wallpapers in one second are two versions, the second above the first" {
  setup_scratch
  local repo=$SCRATCH/repo first second third
  mkdir -p "$repo/src/theme/src" "$repo/theme/palettes/a" "$repo/theme/wallpapers" "$repo/src/other"
  cp "$VERSION" "$repo/theme/wallpapers/version"
  git init -q "$repo"
  commit "$repo" theme/palettes/a/colors.toml
  first=$(version_of "$repo")
  commit "$repo" src/theme/src/wallpaper.rs
  second=$(version_of "$repo")
  # A commit to anything else is no new version.
  commit "$repo" src/other/main.rs
  third=$(version_of "$repo")
  [ "$first" = 20261204.1 ]
  [ "$second" = 20261204.2 ]
  [ "$third" = "$second" ]
  if command -v vercmp >/dev/null; then
    [ "$(vercmp "$second" "$first")" = 1 ]
    # The day goes first: the next day's first commit is above them all.
    [ "$(vercmp 20261205.3 "$second")" = 1 ]
  fi
}

@test "version takes no word but --paths" {
  run "$VERSION" --what
  [ "$status" -eq 2 ]
  [ "$output" = "Usage: version [--paths]" ]
}
