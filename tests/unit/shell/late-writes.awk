# The FileViews in a QML test whose writes may land after the test goes on,
# a line each: "<file> <id>". Run over QML files:
# awk -f late-writes.awk <file>...
# One counts when the test writes it (setText(), setData() or
# writeAdapter(), by its id or the name of the property that holds it) and
# it neither says blockWrites nor hears its writes: Quickshell otherwise
# writes on another thread, to a temporary copy that it syncs to disk and
# then renames into place, and a stub the test has the shell start at once
# can still read the old file (charge-test on CI's disk). Not counted: one
# with blockWrites: true, whose file is in place before setText() returns,
# and one that hears its writes (onSaved, in its own block or in a
# Connections block whose target it is). Comments and strings are left out,
# and a block is read whole, its braces counted. POSIX awk, as the test may
# run under mawk.
function strip(line) {
  gsub(/\\./, "", line)
  gsub(/"[^"]*"/, "\"\"", line)
  gsub(/'[^']*'/, "''", line)
  sub(/\/\/.*/, "", line)
  return line
}

function count(text, brace,   copy) {
  copy = text
  return gsub(brace, "", copy)
}

function flush(   i, written) {
  for (i = 1; i <= n; i++) {
    if (names[i] in heard) continue
    written = "(^|[^A-Za-z0-9_.])" names[i] "[ \t]*\\.[ \t]*(setText|setData|writeAdapter)[ \t]*\\("
    if (all ~ written) print file, names[i]
  }
  n = 0
  all = ""
  split("", heard)
}

FNR == 1 {
  if (NR > 1) flush()
  file = FILENAME
  inside = ""
}

{
  line = strip($0)
  all = all "\n" line
  if (inside == "" && line ~ /(^|[^A-Za-z0-9_.])FileView[ \t]*\{/) {
    inside = "FileView"
    alias = ""
    if (match(line, /property[ \t]+FileView[ \t]+[A-Za-z_][A-Za-z0-9_]*[ \t]*:/)) {
      alias = substr(line, RSTART, RLENGTH)
      sub(/^property[ \t]+FileView[ \t]+/, "", alias)
      sub(/[ \t]*:$/, "", alias)
    }
  } else if (inside == "" && line ~ /(^|[^A-Za-z0-9_.])Connections[ \t]*\{/) {
    inside = "Connections"
  } else if (inside == "") {
    next
  } else {
    body = body "\n" line
    depth += count(line, "{") - count(line, "}")
    if (depth > 0) next
    done()
    next
  }
  depth = 0
  line = substr(line, match(line, inside "[ \t]*\\{"))
  body = "\n" line
  depth = count(line, "{") - count(line, "}")
  if (depth <= 0) done()
}

# A block read whole: a FileView's names, unless it blocks or hears its
# writes; a Connections' target, when it hears a write.
function done(   name) {
  kind = inside
  inside = ""
  if (kind == "Connections") {
    if (body !~ /(function[ \t]+onSaved[ \t]*\(|onSaved[ \t]*:)/) return
    if (match(body, /(^|[^A-Za-z0-9_.])target:[ \t]*[A-Za-z_][A-Za-z0-9_]*/)) {
      name = substr(body, RSTART, RLENGTH)
      sub(/^.*target:[ \t]*/, "", name)
      heard[name] = 1
    }
    return
  }
  if (body ~ /(^|[^A-Za-z0-9_.])blockWrites:[ \t]*true/) return
  if (body ~ /(^|[^A-Za-z0-9_.])onSaved[ \t]*:/) return
  if (alias != "") names[++n] = alias
  if (match(body, /(^|[^A-Za-z0-9_.])id:[ \t]*[A-Za-z_][A-Za-z0-9_]*/)) {
    name = substr(body, RSTART, RLENGTH)
    sub(/^.*id:[ \t]*/, "", name)
    if (name != alias) names[++n] = name
  }
}

END { if (NR > 0) flush() }
