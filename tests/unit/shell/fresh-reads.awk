# The FileViews in a QML test read again at each look that answer with the
# read before, a line each: "<file> <id>". Run over QML files:
# awk -f fresh-reads.awk <file>...
# One counts when the test reload()s it, by its id or the name of the
# property that holds it, and it does not say blockAllReads: Quickshell's
# blockLoading blocks only until the file has loaded once, and one with
# neither never; after that, reload() starts a read in the background, and
# text() answers at once with what the read before found. Not counted: one
# the test waits for (name.waitForJob(), after the reload), and one with
# neither that hears its own reads (onLoaded, onTextChanged, onDataChanged).
# Comments and strings are left out, and a block is read whole, its braces
# counted. POSIX awk, as the test may run under mawk.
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

function flush(   i, again) {
  for (i = 1; i <= n; i++) {
    again = "(^|[^A-Za-z0-9_.])" names[i] "[ \t]*\\.[ \t]*reload[ \t]*\\("
    waited = "(^|[^A-Za-z0-9_.])" names[i] "[ \t]*\\.[ \t]*waitForJob[ \t]*\\("
    if (all ~ again && all !~ waited) print file, names[i]
  }
  n = 0
  all = ""
}

FNR == 1 {
  if (NR > 1) flush()
  file = FILENAME
  inside = 0
}

{
  line = strip($0)
  all = all "\n" line
  if (!inside && line ~ /(^|[^A-Za-z0-9_.])FileView[ \t]*\{/) {
    inside = 1
    depth = 0
    alias = ""
    if (match(line, /property[ \t]+FileView[ \t]+[A-Za-z_][A-Za-z0-9_]*[ \t]*:/)) {
      alias = substr(line, RSTART, RLENGTH)
      sub(/^property[ \t]+FileView[ \t]+/, "", alias)
      sub(/[ \t]*:$/, "", alias)
    }
    body = ""
    line = substr(line, match(line, /FileView[ \t]*\{/))
  }
  if (!inside) next
  body = body "\n" line
  depth += count(line, "{") - count(line, "}")
  if (depth > 0) next
  inside = 0
  if (body ~ /blockAllReads:[ \t]*true/) next
  if (body !~ /blockLoading:[ \t]*true/ && body ~ /on(Loaded|TextChanged|DataChanged)[ \t]*:/) next
  if (alias != "") names[++n] = alias
  if (match(body, /(^|[^A-Za-z0-9_.])id:[ \t]*[A-Za-z_][A-Za-z0-9_]*/)) {
    name = substr(body, RSTART, RLENGTH)
    sub(/^.*id:[ \t]*/, "", name)
    if (name != alias) names[++n] = name
  }
}

END { if (NR > 0) flush() }
