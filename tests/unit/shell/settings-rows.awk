# A row of Settings outside a group, or words drawn against a group's frame,
# a line each: "<file>:<line>: <what>". Run over a Settings view's files:
#   awk -v sections="Section DoctorView ..." -v rows="HoursLine ..." \
#     -v quiet="SettingsSheet ..." -f settings-rows.awk <file>...
#
# A Toggle or a Line that no Section holds: a row is drawn by the Section
# round it (plugins/settings/Section.qml), and one alone would stand bare,
# as switches once stood each in a card of its own. <sections> are the
# types that are a Section: Section, and the views whose root is one. A row
# in a file whose root it is (HoursLine.qml), in an inline component
# (component Depth: Line) or in a Component (a delegate a Section's Repeater
# makes) is a template, used in a Section, and passes.
#
# An item beside the rows of a Section: one that holds a row of its own (a
# Line, a Toggle, a Block, or a type in <rows>, the files whose root is one,
# and the file's own components of one) is a framed group, and what else
# it holds is drawn in the frame unpadded, against its edge. Words for the
# whole group go under it (`footer:`), and a row's words in a Block, which
# pads them as a row. A Repeater, a timer or a process, and a sheet drawn
# elsewhere (a type in <quiet>: SettingsSheet, the files whose root is one
# or a QtObject) draw nothing there, and pass.
#
# A PanelSectionHeader anywhere but in Section.qml: a section's title is
# drawn by its Section, in the column of the page's text, which a title of
# its own would not stand in (Screen Time's "MOST USED" stood at the
# page's edge, 13 px left of every other title).
#
# One meant says why in a `// settings-rows: <why>` comment on the line
# above (Displays' banner that asks to keep new settings). Strings and
# comments are left out. POSIX awk.

function strip(line) {
  gsub(/\\./, "", line)
  gsub(/"[^"]*"/, "\"\"", line)
  sub(/\/\/.*/, "", line)
  return line
}

BEGIN {
  n = split(sections, list, " ")
  for (i = 1; i <= n; i++) isSection[list[i]] = 1
  n = split("Line Toggle Block " rows, list, " ")
  for (i = 1; i <= n; i++) isRow[list[i]] = 1
  n = split("Repeater Instantiator Timer Process Connections FileView WatchedFile Component QtObject Binding SettingsSheet " quiet, list, " ")
  for (i = 1; i <= n; i++) isQuiet[list[i]] = 1
}

# The file read before, once it is read whole (its own components of a row
# may come after their use): each Section's loose items, when it holds a
# row of its own.
function finish(   o, k, held) {
  for (o = 1; o <= objects; o++) {
    held = 0
    for (k = 1; k <= kids[o]; k++)
      if (isRow[kidType[o, k]] || fileRow[kidType[o, k]]) held = 1
    if (!held) continue
    for (k = 1; k <= kids[o]; k++)
      if (!isRow[kidType[o, k]] && !fileRow[kidType[o, k]] && !isQuiet[kidType[o, k]] && !kidMeant[o, k])
        printf "%s:%d: a %s beside the rows of a Section is drawn against its frame: put it in a Block, or under the group (footer:)\n", file, kidLine[o, k], kidType[o, k]
  }
}

FNR == 1 {
  finish()
  file = FILENAME
  depth = 0
  meant = 0
  objects = 0
  # The file's own components of a row.
  split("", fileRow)
}

END { finish() }

{
  allowed = meant
  meant = $0 ~ /^[ \t]*\/\/[ \t]*settings-rows:[ \t]*[^ \t]/
  line = strip($0)
  for (at = 1; at <= length(line); at++) {
    c = substr(line, at, 1)
    if (c == "{") {
      before = substr(line, 1, at - 1)
      type = ""
      # Set to a property (footer: Caption {), not one of what it holds.
      named = 0
      if (match(before, /component[ \t]+[A-Za-z0-9_]+[ \t]*:[ \t]*[A-Z][A-Za-z0-9_.]*[ \t]*$/)) {
        type = substr(before, RSTART, RLENGTH)
        made = type; sub(/^component[ \t]+/, "", made); sub(/[ \t]*:.*$/, "", made)
        sub(/^.*:[ \t]*/, "", type); sub(/[ \t]+$/, "", type)
        if (isRow[type]) fileRow[made] = 1
        type = "component"
      } else if (match(before, /[A-Z][A-Za-z0-9_.]*[ \t]*$/)) {
        type = substr(before, RSTART, RLENGTH)
        sub(/[ \t]+$/, "", type)
        named = substr(before, 1, RSTART - 1) ~ /[A-Za-z0-9_\]][ \t]*:[ \t]*\[?[ \t]*$/ || substr(before, 1, RSTART - 1) ~ /,[ \t]*$/
      }
      # One of what a Section holds.
      if (depth > 0 && isSection[stack[depth]] && !named && type != "" && type != "component") {
        o = objectAt[depth]
        k = ++kids[o]
        kidType[o, k] = type; kidLine[o, k] = FNR; kidMeant[o, k] = allowed
      }
      # A title drawn by itself, not by a Section, stands at the page's edge.
      if (type == "PanelSectionHeader" && FILENAME !~ /(^|\/)Section\.qml$/ && !allowed)
        printf "%s:%d: a PanelSectionHeader outside Section.qml stands at the page's edge: give its title to a Section, a bare one if it holds no row\n", FILENAME, FNR
      if ((type == "Toggle" || type == "Line") && depth > 0) {
        held = 0
        for (d = 1; d <= depth; d++)
          if (isSection[stack[d]] || stack[d] == "Component" || stack[d] == "component") held = 1
        if (!held && !allowed) printf "%s:%d: a %s outside a Section stands bare: put it in one\n", FILENAME, FNR, type
      }
      stack[++depth] = type
      if (isSection[type]) { objectAt[depth] = ++objects; kids[objects] = 0 }
    } else if (c == "}" && depth > 0) {
      depth--
    } else if (c == "[") {
      # A list (footer: [ ... ]): what is in it is the list's.
      stack[++depth] = "["
    } else if (c == "]" && depth > 0) {
      depth--
    }
  }
}
