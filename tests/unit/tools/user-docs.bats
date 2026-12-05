#!/usr/bin/env bats

# The user pages against what Nova installs: every `nova …` command they quote
# runs one of the helpers the package installs, every long option they give
# one is in that helper's source, every group of the nova command they quote
# is in the keys page's table of them, every Super key they name is bound,
# every key of the keys page's tables is bound, every Settings page and menu
# entry they lead to is there under that name, every file of Nova's in /usr
# they name is one `make install` puts there, and how many themes they say
# Nova has, and themes.md's list of them, are the themes it has. The pages
# were written beside the code they describe; a renamed entry, a dropped
# command or option, a moved file or a new theme fails here, not in a
# newcomer's terminal.
#
# What it does not check, so that a pass is not read as more: a short option
# (-v), and that a long one goes with the verb it is given with (only that
# its helper's file, or a compiled helper's crate, has it); a bracketed
# alternative ([toggle|mode auto]), any word after the first verb, and the
# verbs of a compiled helper (nova theme); what a command does with no verb;
# numbers but the themes', defaults and sizes, and paths outside /usr; what
# a key or a value means (only that a key is bound); keys without Super
# outside the keys page's and the README's tables; menu paths not written
# "the menu's A → B"; and a Settings item only by the start of a label,
# title or text in that page's own files.

load ../test_helper

# The user pages, as tools/build-site lists them (its groups, not the other
# lists it has in the same form), and the README and the landing page beside
# them. A page listed that is not there fails here, not silently in a grep.
pages() {
  local names name
  names=$(sed -n '/^groups=(/,/^)/s/^  "[^|]*|\(.*\)"$/\1/p' "$REPO_ROOT/tools/build-site" | tr ' ' '\n' | grep .)
  [[ -n $names ]] || return 1
  for name in $names; do
    [[ -f $REPO_ROOT/docs/$name.md ]] || { echo "tools/build-site lists docs/$name.md, which is not there" >&2; return 1; }
    echo "docs/$name.md"
  done
  printf '%s\n' README.md site/index.html
}

# The helpers the package puts in /usr/lib/nova/bin, a line each as name, tab,
# the file it is made from (- for a compiled one), from what `make install`
# would run: each file installed there by name, each one a -t puts there, each
# link, and the shell plugins' commands (SHELL_CLI's loop).
installed_helpers() {
  local line word files source
  (cd "$REPO_ROOT" && make -s -n DESTDIR=/R CARGO_TARGET_DIR=/T install) |
    sed -e ':a' -e '/\\$/N; s/\\\n//; ta' |
    while IFS= read -r line; do
      if [[ $line == *"for link in "* ]]; then
        files=${line#*for link in }
        files=${files%%;*}
        for word in $files; do printf 'nova-%s\tsrc/shell/plugins/%s\n' "${word%%:*}" "${word#*:}"; done
      elif [[ $line == *"-t /R/usr/lib/nova/bin "* ]]; then
        files=${line#*-t /R/usr/lib/nova/bin }
        for word in $files; do
          (cd "$REPO_ROOT" && compgen -G "$word") | sed 's#^\(.*/\)\{0,1\}\([^/]*\)$#\2\t&#'
        done
      elif [[ $line =~ ([^ ]+)\ /R/usr/lib/nova/bin/(nova-[a-z0-9-]+)$ ]]; then
        source=${BASH_REMATCH[1]}
        [[ $source == /T/* || $source == ../* ]] && source=-
        printf '%s\t%s\n' "${BASH_REMATCH[2]}" "$source"
      fi
    done | sort -u
}

# Every `nova …` a page quotes, a line each, without a leading sudo: in
# backticks, in <code>, and on the lines of its shell blocks.
quoted_commands() {
  local page
  while IFS= read -r page; do
    grep -ohE '`(sudo )?nova [^`]*`' "$REPO_ROOT/$page" | tr -d '`'
    grep -ohE '<code>(sudo )?nova [^<]*</code>' "$REPO_ROOT/$page" | sed 's#</\?code>##g'
    awk '/^```/ { block = !block; next } block' "$REPO_ROOT/$page" | sed 's/ *#.*//' | grep -E '^(sudo )?nova ' || true
  done < <(pages) | sed 's/^sudo //' | sort -u
}

# A command a line for each alternative its words give: `nova restart
# shell|audio` is nova restart shell and nova restart audio (a Markdown
# table writes the | as \|).
alternatives() { # command line
  local words=() i alternative
  read -ra words <<<"${1//\\|/|}"
  for i in "${!words[@]}"; do
    [[ ${words[i]} =~ ^[a-z0-9-]+(\|[a-z0-9-]+)+$ ]] || continue
    for alternative in ${words[i]//|/ }; do
      words[i]=$alternative
      echo "${words[*]}"
    done
    return 0
  done
  echo "${words[*]}"
}

# The helper `nova <words>` runs, as src/cli/nova picks it: the longest name
# its leading words spell, then a tab and the word after them; or, for a
# group's name alone (nova apps), the group, which it lists.
helper_for() { # command line
  local words=() leading=() word n name
  read -ra words <<<"${1#nova }"
  for word in "${words[@]}"; do
    [[ $word =~ ^[a-z0-9][a-z0-9-]*$ ]] || break
    leading+=("$word")
  done
  for ((n = ${#leading[@]}; n > 0; n--)); do
    name=nova-$(IFS=-; echo "${leading[*]:0:n}")
    [[ $name != nova-launch ]] || continue
    [[ -n ${SOURCES[$name]:-} ]] && { printf '%s\t%s\n' "$name" "${words[n]:-}"; return 0; }
  done
  ((${#words[@]} == 1 && ${#leading[@]} == 1)) && [[ $HELPERS == *$'\n'"nova-${leading[0]}-"* ]] && { echo "nova-${leading[0]}-"; return 0; }
  return 1
}

# Whether the script <file> takes <word> as a verb: a pattern of a case that
# dispatches its first argument (case $1, ${1:-}, $#:${1:-}, or on $command,
# $cmd, $verb, $action or the words left after the options, outside any
# function but main), alone or among others (toggle | summon), and maybe
# after the count of arguments it goes with (2:show, *:add). An arm of a case
# inside another arm is not one: it took `nova power gpu off` for a verb,
# from mode's own `2:off)`. A function written on one line ends on that line:
# one before the case left the whole script counted as its body, and so as a
# script with no such case, which is taken at any depth.
takes_verb() { # file word
  awk -v verb="$2" '
    function count(text, word,   n, rest) {
      n = 0; rest = " " text " "
      while (match(rest, "[^A-Za-z0-9_]" word "[^A-Za-z0-9_]")) { n++; rest = substr(rest, RSTART + RLENGTH - 1) }
      return n
    }
    BEGIN { arm = "^[[:space:]]*[(]?([^)#]*[ |])?([0-9*]+:)?" verb "[[:space:]]*([|]|[)])" }
    { line = $0; sub(/^[[:space:]]*#.*/, "", line); sub(/[[:space:]]#.*/, "", line) }
    line ~ /^[A-Za-z_][A-Za-z0-9_:.-]*[[:space:]]*[(][)][[:space:]]*[{]/ {
      fn = line; sub(/[[:space:]]*[(].*/, "", fn)
      if (line ~ /;[[:space:]]*[}][[:space:]]*$/) fn = ""
    }
    line ~ /^[}]/ { fn = "" }
    line ~ arm { anywhere = 1; if (own && depth == own) found = 1 }
    {
      # A case on a word, on a quoted string or on one $( ), which may hold spaces.
      opened = (line ~ /(^|[^A-Za-z0-9_])case[[:space:]]+("[^"]*"|[$][(][^)]*[)]|[^[:space:]]+)[[:space:]]+in([[:space:]]|$)/) ? 1 : 0
      if (opened && depth == 0 && (fn == "" || fn == "main") &&
        line ~ /case[[:space:]]+"?([$]#:)?[$]([{]1[:}]|1([^0-9]|$)|[{]?(command|cmd|verb|action|words)([^A-Za-z0-9_]|$))/) { own = 1; dispatches = 1 }
      depth += opened - count(line, "esac")
      if (depth < 1) { own = 0; depth = 0 }
    }
    END { exit !(dispatches ? found : anywhere) }
  ' "$REPO_ROOT/$1"
}

@test "every nova command the user pages quote runs a helper the package installs, with a verb it takes" {
  local name source
  declare -A SOURCES=()
  while IFS=$'\t' read -r name source; do SOURCES[$name]=$source; done < <(installed_helpers)
  HELPERS=$'\n'$(printf '%s\n' "${!SOURCES[@]}" | sort)
  # A sample of what is there, so that a parse gone wrong fails here.
  for name in nova-theme nova-settings nova-dictation nova-usb nova-patch nova-power nova-pinentry; do
    [[ -n ${SOURCES[$name]:-} ]] || { echo "the install's helpers lack $name: the parse is wrong" >&2; return 1; }
  done
  [ "${SOURCES[nova-dictation]}" = src/shell/plugins/dictation/bin/dictation ]
  [ "${SOURCES[nova-power]}" = src/power/bin/nova-power ]
  [ "${SOURCES[nova-theme]}" = - ]
  local missing=() quoted command resolved verb
  [ "$(quoted_commands | wc -l)" -ge 80 ]
  while IFS= read -r quoted; do
    # The dispatcher's own: its help, its form, and --version, which it
    # answers as nova version (tests/unit/cli/version.bats).
    case $quoted in "nova help"* | "nova <group>"* | "nova --version") continue ;; esac
    while IFS= read -r command; do
      resolved=$(helper_for "$command") || { missing+=("$command: no helper"); continue; }
      name=${resolved%%$'\t'*} verb=${resolved#*$'\t'}
      # A word after the helper's name is a verb of its script's, where it is
      # a script (a compiled helper's are its own business).
      source=${SOURCES[$name]:--}
      [[ $resolved == *$'\t'* && $verb =~ ^[a-z][a-z-]*$ && $source != - ]] || continue
      takes_verb "$source" "$verb" || missing+=("$command: $name takes no verb $verb")
    done < <(alternatives "$quoted")
  done < <(quoted_commands)
  ((${#missing[@]} == 0)) || { printf '%s\n' "${missing[@]}" >&2; return 1; }
}

# The long options the pages give a command, a line each as the command, a
# tab and the option: those in its quoted form (`nova update --apps-only
# [--only <app>]`), and one quoted alone after it on the same line, which is
# the command's (`nova sleep report` … `--days 30`).
quoted_options() {
  local page
  while IFS= read -r page; do
    sed 's#</\?code>#`#g' "$REPO_ROOT/$page" | awk '
      /^```/ { block = !block; next }
      block {
        line = $0; sub(/ *#.*/, "", line); sub(/^sudo /, "", line)
        if (line ~ /^nova /) options(line, line)
        next
      }
      {
        last = ""; rest = $0
        while (match(rest, /`[^`]+`/)) {
          span = substr(rest, RSTART + 1, RLENGTH - 2); rest = substr(rest, RSTART + RLENGTH)
          sub(/^sudo /, "", span)
          if (span ~ /^nova /) { last = span; options(span, span) }
          else if (span ~ /^--[a-z]/ && last != "") options(last, span)
        }
      }
      function options(command, text) {
        while (match(text, /--[a-z][a-z0-9-]*/)) {
          print command "\t" substr(text, RSTART, RLENGTH); text = substr(text, RSTART + RLENGTH)
        }
      }'
  done < <(pages) | sort -u
}

# Where a helper's options are written: its script, or for a compiled one
# the source of the crate that builds a program of its name.
helper_source() { # helper
  local source=${SOURCES[$1]:--} cargo
  if [[ $source != - ]]; then
    echo "$REPO_ROOT/$source"
    return 0
  fi
  cargo=$(grep -lxF "name = \"$1\"" "$REPO_ROOT"/src/*/Cargo.toml "$REPO_ROOT"/src/*/*/Cargo.toml 2>/dev/null | head -n 1)
  [[ -n $cargo ]] || return 1
  echo "${cargo%/Cargo.toml}/src"
}

@test "every long option the user pages give a nova command is one its helper's source has" {
  local name source quoted option resolved where missing=()
  declare -A SOURCES=()
  while IFS=$'\t' read -r name source; do SOURCES[$name]=$source; done < <(installed_helpers)
  HELPERS=$'\n'$(printf '%s\n' "${!SOURCES[@]}" | sort)
  # A sample, so that a parse gone wrong fails here: a script's and a
  # compiled helper's, and an option quoted alone after its command.
  quoted_options | grep -qxF $'nova update --apps-only [--only <app>]\t--only'
  quoted_options | grep -qxF $'nova sleep report\t--days'
  [ "$(quoted_options | wc -l)" -ge 10 ]
  [[ $(helper_source nova-sleep-report) == "$REPO_ROOT/src/sleep/src" ]]
  while IFS=$'\t' read -r quoted option; do
    # The dispatcher's own.
    [[ $quoted != "nova --version" ]] || continue
    resolved=$(helper_for "$(alternatives "$quoted" | head -n 1)") || { missing+=("$quoted: no helper"); continue; }
    name=${resolved%%$'\t'*}
    where=$(helper_source "$name") || { missing+=("$quoted: no source for $name"); continue; }
    # The option as a word of its own: --all is not --allow-downgrade.
    grep -rqE -- "(^|[^A-Za-z0-9-])$option([^A-Za-z0-9-]|\$)" "$where" || missing+=("$quoted: $name has no $option")
  done < <(quoted_options)
  ((${#missing[@]} == 0)) || { printf '%s\n' "${missing[@]}" >&2; return 1; }
}

# The groups the keys page's table of the nova command names: nova settings,
# nova menu summon, a line each as the group's word.
table_groups() {
  awk '/^## The nova command/ { table = 1 } table && /^\| `nova /' "$REPO_ROOT/docs/keys.md" |
    grep -oE '`nova [a-z0-9]+' | sed 's/^`nova //' | sort -u
}

@test "every group of the nova command a user page quotes is in the keys page's table of the nova command" {
  local groups group missing=()
  groups=$(table_groups)
  [ "$(wc -l <<<"$groups")" -ge 25 ]
  grep -qx power <<<"$groups"
  while IFS= read -r group; do
    # The dispatcher's own help.
    [[ $group != help ]] || continue
    grep -qxF "$group" <<<"$groups" || missing+=("nova $group")
  done < <(quoted_commands | sed -n 's/^nova \([a-z0-9]\{1,\}\)\( .*\)\{0,1\}$/\1/p' | sort -u)
  ((${#missing[@]} == 0)) || { printf 'not in the keys page'"'"'s table: %s\n' "${missing[@]}" >&2; return 1; }
}

@test "the Settings pages the user pages open by name are pages nova settings opens" {
  local known page bad=()
  known=$(sed -n 's/^PAGES="\(.*\)"$/\1/p' "$REPO_ROOT/src/cli/bin/nova-settings")
  [[ -n $known ]]
  # The last column of using.md's table of pages, and nova settings <page>.
  while IFS= read -r page; do
    [[ " $known " == *" $page "* ]] || bad+=("$page")
  done < <(grep -ohE '\| `[a-z-]+` \|$' "$REPO_ROOT/docs/using.md" | tr -d '|` ';
    quoted_commands | sed -n 's/^nova settings \([a-z-]*\)$/\1/p')
  [ "$(grep -cE '\| `[a-z-]+` \|$' "$REPO_ROOT/docs/using.md")" -ge 15 ]
  ((${#bad[@]} == 0)) || { printf 'no Settings page: %s\n' "${bad[@]}" >&2; return 1; }
}

# The sidebar's names of Settings' pages, a line each.
settings_pages() {
  sed -n 's/^ *{ id: "[a-z-]*", label: "\([^"]*\)".*/\1/p' "$REPO_ROOT/src/shell/plugins/settings/Panel.qml"
}

# What one of Settings' pages says: the labels, titles and buttons in its
# block of Panel.qml (the Component whose page has that title) and in the
# Settings files it uses, and the files those use, a line each. Not the
# page's own title, which names nothing on it, nor a word of one or two
# letters ("to", between two times).
page_words() { # page's title
  local dir=$REPO_ROOT/src/shell/plugins/settings type file title=$1
  local -a queue=() seen=()
  local block
  block=$(awk -v title="title: \"$1\"" '/^  Component [{]/ { if (hit) exit; text = "" }
    { text = text $0 "\n" } index($0, title) { hit = 1 } END { if (hit) printf "%s", text }' "$dir/Panel.qml")
  [[ -n $block ]] || return 0
  words_in() { grep -ohE '(label|title|text): "[^"]+"' | sed 's/^[a-z]*: "\(.*\)"$/\1/' | { grep -vxF -- "$title" || true; } | { grep -E '.{3}' || true; }; }
  words_in <<<"$block"
  mapfile -t queue < <(grep -oE '\b[A-Z][A-Za-z]+ \{' <<<"$block" | sed 's/ {$//' | sort -u)
  while ((${#queue[@]})); do
    type=${queue[0]}
    queue=("${queue[@]:1}")
    file=$dir/$type.qml
    [[ -f $file && " ${seen[*]} " != *" $type "* ]] || continue
    seen+=("$type")
    words_in <"$file"
    mapfile -t -O "${#queue[@]}" queue < <(grep -oE '\b[A-Z][A-Za-z]+ \{' "$file" | sed 's/ {$//' | sort -u)
  done
}

@test "every Settings → page the user pages name is in Settings, and what they name on it too" {
  local sidebar words text page rest found after bad=() page_file
  sidebar=$(settings_pages)
  [ "$(wc -l <<<"$sidebar")" -ge 15 ]
  # A page's words are its own: Software Update's button is not on About.
  words=$(page_words "Software Update")
  grep -qx 'Test release candidates' <<<"$words"
  fails grep -qx 'Transparent' <<<"$words"
  while IFS= read -r page_file; do
    # "Settings → Page", then maybe " → What is on it", Markdown's ** dropped.
    while IFS= read -r text; do
      text=${text#Settings → }
      found=''
      while IFS= read -r page; do
        [[ $text == "$page"* && ${#page} -gt ${#found} ]] && found=$page
      done <<<"$sidebar"
      [[ -n $found ]] || { bad+=("Settings → $text"); continue; }
      rest=${text#"$found"}
      [[ $rest == " → "* ]] || continue
      rest=${rest# → }
      words=$(page_words "$found")
      found=''
      # The start of what the page says, up to the end of a word: "to" is
      # not the start of "Touchscreen".
      while IFS= read -r page; do
        [[ -n $page && ${rest,,} == "${page,,}"* ]] || continue
        after=${rest:${#page}:1}
        [[ $after == [[:alnum:]] ]] || found=yes
      done <<<"$words"
      [[ -n $found ]] || bad+=("Settings → $text")
    done < <(sed 's/\*\*//g' "$REPO_ROOT/$page_file" | grep -oE 'Settings → [^.,;:()]+')
  done < <(pages)
  ((${#bad[@]} == 0)) || { printf 'not in Settings: %s\n' "${bad[@]}" >&2; return 1; }
}

# The menu's entries as id, tab, label, from menu.jsonc's one line each.
menu_entries() {
  sed -n 's/^ *"\([a-z0-9.-]*\)": {.*"label":"\([^"]*\)".*/\1\t\2/p' "$REPO_ROOT/data/defaults/menu.jsonc"
}

@test "every path in the menu the user pages give, as the menu's A → B, is the menu's" {
  local entries text top child id label found bad=() page
  entries=$(menu_entries)
  [ "$(wc -l <<<"$entries")" -ge 60 ]
  while IFS= read -r page; do
    while IFS= read -r text; do
      top=${text%% → *}
      child=${text#* → }
      id=$(awk -F'\t' -v l="$top" '$1 !~ /\./ && $2 == l { print $1 }' <<<"$entries")
      [[ -n $id ]] || { bad+=("$text"); continue; }
      found=''
      while IFS=$'\t' read -r _ label; do
        [[ $child == "$label"* ]] && found=yes
      done < <(awk -F'\t' -v p="$id." 'index($1, p) == 1 && substr($1, length(p) + 1) !~ /\./' <<<"$entries")
      [[ -n $found ]] || bad+=("$text")
    # Markdown's ** dropped: the menu's Style → **Transparent Menu Bar**.
    done < <(sed 's/\*\*//g' "$REPO_ROOT/$page" | grep -oE "menu's [A-Z][A-Za-z ]* → [A-Z][^.,;]*" | sed "s/^menu's //")
  done < <(pages)
  ((${#bad[@]} == 0)) || { printf 'not in the menu: %s\n' "${bad[@]}" >&2; return 1; }
}

# The files of Nova's in /usr the pages name, a line each: a path with
# "nova" in it, in backticks or <code>, without a trailing full stop.
named_paths() {
  local page
  while IFS= read -r page; do
    sed 's#</\?code>#`#g' "$REPO_ROOT/$page" | grep -oE '`[^`]*/usr/[^`]*`' | grep -oE '/usr/[A-Za-z0-9_.@+/-]*nova[A-Za-z0-9_.@+/-]*' | sed 's/\.$//'
  done < <(pages) | sort -u
}

# Whether an install rule names <path> as where it installs, as the Makefiles
# spell it ($(DESTDIR)$(NOVA_SHARE)/wallpapers): for what the tree
# install_tree lays out lacks, a target it leaves out (the cursor, the ad
# blocker) or one of another package's. A file a rule puts in a folder it
# names (install -t) is not found so.
install_rule_names() { # path
  local spelled
  case $1 in
    /usr/lib/nova/bin/*) spelled='$(NOVA_BIN)/'${1#/usr/lib/nova/bin/} ;;
    /usr/lib/nova/*) spelled='$(NOVA_LIB)/'${1#/usr/lib/nova/} ;;
    /usr/share/nova/*) spelled='$(NOVA_SHARE)/'${1#/usr/share/nova/} ;;
    *) spelled='$(PREFIX)/'${1#/usr/} ;;
  esac
  cat "$REPO_ROOT"/Makefile "$REPO_ROOT"/*/install.mk "$REPO_ROOT"/*/*/install.mk |
    awk -v name="\$(DESTDIR)${spelled%/}" '
      { line = $0
        while ((i = index(line, name)) > 0) {
          after = substr(line, i + length(name), 1)
          if (after == "" || after == "/" || after == " " || after == ";") found = 1
          line = substr(line, i + length(name))
        } }
      END { exit !found }'
}

@test "every file of Nova's in /usr the user pages name is one make install puts there" {
  local root=$BATS_TEST_TMPDIR/root path missing=()
  [ "$(named_paths | wc -l)" -ge 5 ]
  named_paths | grep -qxF /usr/share/nova/default/menu.jsonc
  # Where the cursor goes, which install_tree leaves out.
  install_rule_names /usr/share/icons/Nova
  fails install_rule_names /usr/share/icons/Nov
  install_tree "$root"
  while IFS= read -r path; do
    [[ -e $root$path ]] || install_rule_names "$path" || missing+=("$path")
  done < <(named_paths)
  ((${#missing[@]} == 0)) || { printf 'not installed: %s\n' "${missing[@]}" >&2; return 1; }
}

# Every key data/hypr/keys binds, as "MODS+KEY" with its modifiers in a fixed
# order and everything in capitals, a line each.
bound_keys() {
  HYPR=$REPO_ROOT/data/hypr lua -e '
    local anything
    anything = setmetatable({}, { __index = function() return anything end, __call = function() return {} end })
    hl = setmetatable({
      bind = function(keys) print(keys) return { unbind = function() end } end,
      on = function() end,
      get_layers = function() return {} end,
    }, { __index = function() return anything end })
    dofile(os.getenv("HYPR") .. "/lib.lua")
    nova.bind_while_layer = function(_, make) make() end
    for file in io.popen("ls " .. os.getenv("HYPR") .. "/keys/*.lua"):lines() do dofile(file) end' </dev/null | normal_keys
}

# Key combinations, "SUPER + SHIFT + B" or "Super+Shift+B", in one form.
normal_keys() {
  awk '{
    gsub(/ *\+ */, "+"); n = split(toupper($0), part, "+")
    mods = ""
    split("SUPER SHIFT CTRL ALT", order, " ")
    for (o = 1; o <= 4; o++) for (i = 1; i < n; i++) if (part[i] == order[o]) mods = mods order[o] "+"
    print mods part[n]
  }'
}

# A key as the pages write it, as Hyprland names it.
hypr_key() { # key
  case ${1,,} in
    [1-9]) echo "CODE:1$(($1 - 1))" ;;
    0) echo CODE:19 ;;
    minus) echo CODE:20 ;;
    equals) echo CODE:21 ;;
    slash) echo CODE:61 ;;
    arrows) echo LEFT ;;
    drag) echo MOUSE:272 ;;
    right-drag) echo MOUSE:273 ;;
    *) echo "${1^^}" ;;
  esac
}

# The combinations a cell or a sentence writes out: "Super+Ctrl+A, B, W"
# gives Super+Ctrl+A, Super+Ctrl+B and Super+Ctrl+W; "Super+1 to Super+0"
# and "Super+Alt+1 to 5" every number between, in the keyboard's order; and
# "Super+arrows" the four. One ending in a modifier is no key.
written_keys() {
  local text part mods key range one
  while IFS= read -r text; do
    mods=''
    while IFS= read -r part; do
      range=''
      if [[ $part == *" to "* ]]; then
        range=${part##* to }
        part=${part%% to *}
      fi
      part=${part// /}
      range=${range// /}
      if [[ $part == *+* ]]; then
        mods=${part%+*}+
        key=${part##*+}
      else
        # The modifiers of the one before, or none for a key alone (Print).
        key=$part
      fi
      case ${key,,} in super | shift | ctrl | alt | "") continue ;; esac
      if [[ -n $range && $key == [0-9] && ${range##*+} == [0-9] ]]; then
        one=1234567890
        one=${one#*"$key"}
        one=$key${one%"${range##*+}"*}${range##*+}
        grep -o . <<<"$one"
      elif [[ ${key,,} == arrows ]]; then
        printf '%s\n' LEFT RIGHT UP DOWN
      else
        echo "$key"
      fi | while IFS= read -r one; do echo "$mods$(hypr_key "$one")"; done
    done < <(sed -E 's/, | or /\n/g' <<<"$text")
  done | normal_keys
}

# The keys of every shortcut of Nova's, as Settings → Keyboard Shortcuts
# lists them: the binds in a section with a description (lib.lua keeps them
# in nova.shortcuts), not those a layer makes as it opens.
shortcut_keys() {
  HYPR=$REPO_ROOT/data/hypr lua -e '
    local anything
    anything = setmetatable({}, { __index = function() return anything end, __call = function() return {} end })
    hl = setmetatable({
      bind = function() return { unbind = function() end } end,
      on = function() end,
    }, { __index = function() return anything end })
    dofile(os.getenv("HYPR") .. "/lib.lua")
    for file in io.popen("ls " .. os.getenv("HYPR") .. "/keys/*.lua"):lines() do dofile(file) end
    for _, shortcut in ipairs(nova.shortcuts) do
      if shortcut.description then print(shortcut.keys) end
    end' </dev/null | normal_keys
}

# The first column of each table on <page>, but the command table's, as keys.
table_keys() { # page
  awk -F'|' '/^## The nova command/ { stop = 1 } !stop && /^\| [A-Z]/ && $2 !~ /^ (Key|Group|Command) $/ { print $2 }' "$REPO_ROOT/$1" |
    sed 's/Calculator key/XF86Calculator/; s/^ *//; s/ *$//' | written_keys
}

@test "every key the keys page's tables list, and every Super key a user page names, is bound" {
  local bound keys missing=() key page
  bound=$(bound_keys)
  [ "$(wc -l <<<"$bound")" -ge 150 ]
  grep -qxF "SUPER+SPACE" <<<"$bound"
  # The first column of each table on the keys page and the README's, but
  # the command table's.
  keys=$(table_keys docs/keys.md; table_keys README.md)
  [ "$(wc -l <<<"$keys")" -ge 80 ]
  # And Super's, wherever a page names one.
  keys+=$'\n'$(while IFS= read -r page; do
    grep -oE 'Super(\+[A-Za-z0-9-]+)+(, [A-Z0-9][a-z0-9]*\b)*' "$REPO_ROOT/$page"
  done < <(pages) | written_keys)
  while IFS= read -r key; do
    [[ -z $key ]] || grep -qxF "$key" <<<"$bound" || missing+=("$key")
  done < <(sort -u <<<"$keys")
  ((${#missing[@]} == 0)) || { printf 'not bound: %s\n' "${missing[@]}" >&2; return 1; }
}

@test "every shortcut of Nova's is in the keys page's tables, but the media keys and the wheel, which it names in words" {
  local written missing=() key
  written=$(table_keys docs/keys.md)
  [ "$(wc -l <<<"$written")" -ge 150 ]
  while IFS= read -r key; do
    [[ $key == *XF86* || $key == *MOUSE_* ]] && continue
    grep -qxF "$key" <<<"$written" || missing+=("$key")
  done < <(shortcut_keys | sort -u)
  [ "$(shortcut_keys | wc -l)" -ge 150 ]
  ((${#missing[@]} == 0)) || { printf 'not on the keys page: %s\n' "${missing[@]}" >&2; return 1; }
}

@test "the themes the pages count, and themes.md's list of them, are the themes Nova has" {
  local themes count word listed bad=() page said
  local -a words=(none one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty)
  themes=$(find "$REPO_ROOT/theme/palettes" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort)
  count=$(wc -l <<<"$themes")
  ((count >= 10 && count <= 20))
  word=${words[count]}
  # "Nova has twelve: `adaptive`, `catppuccin` (…), …", and nothing else.
  said=$(sed -n 's/^Nova has \([a-z]*\): .*/\1/p' "$REPO_ROOT/docs/themes.md")
  [[ $said == "$word" ]] || bad+=("docs/themes.md: Nova has $said")
  listed=$(sed -n 's/^Nova has [a-z]*: //p' "$REPO_ROOT/docs/themes.md" | grep -oE '`[a-z0-9-]+`' | tr -d '`' | sort)
  [[ $listed == "$themes" ]] || bad+=("docs/themes.md lists: $(echo $listed)")
  # "Twelve themes reach the bar, …", wherever a page says how many reach it.
  while IFS= read -r page; do
    while IFS= read -r said; do
      [[ ${said,,} == "$word" ]] || bad+=("$page: $said themes reach")
    done < <(grep -oE '\b[A-Za-z]+ themes reach\b' "$REPO_ROOT/$page" | sed 's/ themes reach$//')
  done < <(pages)
  [ "$(for page in $(pages); do grep -oE '\b[A-Za-z]+ themes reach\b' "$REPO_ROOT/$page"; done | wc -l)" -ge 2 ]
  ((${#bad[@]} == 0)) || { echo "Nova has $word themes, not as these say:" >&2; printf '  %s\n' "${bad[@]}" >&2; return 1; }
}

# The files under src and data in <root> (the repository, by default) that
# read the clock's hours: a QML or JavaScript file that imports
# Commons/ClockFormat.js, in either quotes and under whatever name, and so
# finds it however it calls it (ClockFormat.timeOf(t), CF.timeOf(t), a
# map(CF.timeOf)), and a script that runs nova-clock-time or reads
# nova-shell-config's clock_hours. Read with grep, not git, which in a tree
# it cannot read would find none.
clock_readers() { # [root]
  (cd "${1:-$REPO_ROOT}" && grep -rlE --exclude-dir=target \
    -e "^[[:space:]]*\\.?import[[:space:]]+([\"'])[^\"']*ClockFormat\\.js\\1" -e 'nova-clock-time|\bclock_hours\b' -- src data) |
    LC_ALL=C sort
}

# Every place that shows a time of day on the bar clock's hours, and the
# words using.md's "24-hour time" line names it by: a file that reads them
# (clock_readers) is one of these, or of the clock's own; a new one fails
# here until the page says it follows the clock too, as the clipboard,
# Super+Ctrl+Alt+T and the mobile data's messages once did not.
@test "using.md names every place that shows a time of day on the clock's hours" {
  local line file words readers said bad=()
  local -A named=()
  local -a places=(
    "src/shell/plugins/calendar/Panel.qml|The calendar"
    "src/shell/plugins/calendar/Service.qml|The calendar"
    "src/shell/plugins/settings/NightLightView.qml|Night Light's"
    "src/shell/plugins/settings/NotificationsView.qml|Do Not Disturb's hours"
    "src/shell/plugins/settings/HoursLine.qml|Do Not Disturb's hours"
    "src/shell/plugins/settings/BatteryLifeView.qml|Battery's"
    "src/shell/plugins/settings/ScreenTimeView.qml|Screen Time's charts"
    "src/shell/plugins/file-picker/FilePicker.qml|the file picker"
    "src/shell/plugins/file-picker/FilePickerModel.js|the file picker"
    "src/shell/plugins/clipboard/Clipboard.qml|the clipboard's pictures"
    "src/shell/plugins/clipboard/ClipboardHistory.js|the clipboard's pictures"
    "src/cli/bin/nova-notification-time|Super+Ctrl+Alt+T's notification"
    "src/shell/plugins/mobile-data/bin/mobile-data|the mobile data's messages"
  )
  # The clock, its readers for the shell and the commands, and Date & Time,
  # which sets it, are its own.
  local own='^(src/shell/Commons/ClockFormat\.js|src/cli/bin/nova-(clock-time|shell-config)|src/shell/plugins/panels/clock/.*|src/shell/plugins/settings/DateTime(View\.qml|Model\.js)|.*\.md)$'
  said=$(grep -m 1 '^- 24-hour time ' "$REPO_ROOT/docs/using.md")
  [ -n "$said" ]
  for line in "${places[@]}"; do
    file=${line%%|*} words=${line#*|}
    named[$file]=1
    [[ -f $REPO_ROOT/$file ]] || bad+=("$file: listed here, but not there")
    [[ $said == *"$words"* ]] || bad+=("$file: using.md does not name $words among what follows the clock")
  done
  readers=$(clock_readers | grep -vE "$own")
  [ -n "$readers" ]
  for file in $readers; do
    [[ -n ${named[$file]:-} ]] || bad+=("$file: reads the clock's hours, and is not listed here, nor said in using.md")
  done
  ((${#bad[@]} == 0)) || { printf '%s\n' "${bad[@]}" >&2; return 1; }
}

@test "the clock's readers are found under any name, in a tree git does not read" {
  setup_scratch
  local a=$SCRATCH/src/shell/plugins/a
  mkdir -p "$a" "$SCRATCH/src/cli/bin" "$SCRATCH/data/x"
  printf '%s\n' 'import "../../Commons/ClockFormat.js" as Hours' 'Text { text: Hours.timeOf(t, true) }' >"$a/Alias.qml"
  printf '%s\n' '.import "../../Commons/ClockFormat.js" as CF' 'function labels(times) { return times.map(CF.timeOf) }' >"$a/Passed.js"
  printf '%s\n' '  import  "../../Commons/ClockFormat.js"  as ClockFormat' >"$a/Spaced.qml"
  printf '%s\n' "import '../../Commons/ClockFormat.js' as Hours" 'Text { text: Hours.timeOf(t, true) }' >"$a/Single.qml"
  printf '%s\n' '#!/bin/bash' 'at=$(nova-clock-time "$1")' >"$SCRATCH/src/cli/bin/nova-x"
  printf '%s\n' '#!/bin/bash' 'source nova-shell-config' '[[ $(clock_hours) == 12 ]]' >"$SCRATCH/data/x/hours"
  # None: a comment that names it, another file imported, a function of the
  # same name's start, and a build's output.
  printf '%s\n' '// as Commons/ClockFormat.js has it' 'import "../../Commons/Util.js" as Util' >"$a/Said.qml"
  printf '%s\n' '#!/bin/bash' 'clock_hours_shown=24' >"$SCRATCH/src/cli/bin/nova-y"
  mkdir -p "$SCRATCH/src/target/release"
  printf '%s\n' 'nova-clock-time' >"$SCRATCH/src/target/release/build.log"
  run clock_readers "$SCRATCH"
  teardown_scratch
  [ "$output" = "data/x/hours
src/cli/bin/nova-x
src/shell/plugins/a/Alias.qml
src/shell/plugins/a/Passed.js
src/shell/plugins/a/Single.qml
src/shell/plugins/a/Spaced.qml" ]
}
