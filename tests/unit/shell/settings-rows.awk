# A row of Settings outside a group: a Toggle or a Line in a Settings view
# that no Section holds, a line each: "<file>:<line>: <what>". A row is drawn
# by the Section round it (plugins/settings/Section.qml): one alone would
# stand bare, as switches once stood each in a card of its own.
#   awk -v sections="Section DoctorView ..." -f settings-rows.awk <file>...
# <sections> are the types that are a Section: Section, and the views whose
# root is one. A row in a file whose root it is (HoursLine.qml), in an
# inline component (component Depth: Line) or in a Component (a delegate a
# Section's Repeater makes) is a template, used in a Section, and passes.
# A row meant to stand alone says why in a `// settings-rows: <why>` comment
# on the line above (Displays' banner that asks to keep new settings).
# Strings and comments are left out. POSIX awk.

function strip(line) {
  gsub(/\\./, "", line)
  gsub(/"[^"]*"/, "\"\"", line)
  sub(/\/\/.*/, "", line)
  return line
}

BEGIN {
  n = split(sections, list, " ")
  for (i = 1; i <= n; i++) isSection[list[i]] = 1
}

FNR == 1 { depth = 0; meant = 0 }

{
  allowed = meant
  meant = $0 ~ /^[ \t]*\/\/[ \t]*settings-rows:[ \t]*[^ \t]/
  line = strip($0)
  for (at = 1; at <= length(line); at++) {
    c = substr(line, at, 1)
    if (c == "{") {
      before = substr(line, 1, at - 1)
      type = ""
      if (match(before, /component[ \t]+[A-Za-z0-9_]+[ \t]*:[ \t]*[A-Z][A-Za-z0-9_.]*[ \t]*$/)) type = "component"
      else if (match(before, /[A-Z][A-Za-z0-9_.]*[ \t]*$/)) {
        type = substr(before, RSTART, RLENGTH)
        sub(/[ \t]+$/, "", type)
      }
      if ((type == "Toggle" || type == "Line") && depth > 0) {
        held = 0
        for (d = 1; d <= depth; d++)
          if (isSection[stack[d]] || stack[d] == "Component" || stack[d] == "component") held = 1
        if (!held && !allowed) printf "%s:%d: a %s outside a Section stands bare: put it in one\n", FILENAME, FNR, type
      }
      stack[++depth] = type
    } else if (c == "}" && depth > 0) {
      depth--
    }
  }
}
