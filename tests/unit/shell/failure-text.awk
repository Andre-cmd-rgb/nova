# What a QML file does with a command's stderr other than hand it to
# Util.failureText, a line each, "<file>:<line>: <what>". Run on one file at
# a time, given twice: awk -f failure-text.awk <file> <file>
#
# A command's stderr is a StdioCollector given as a Process's stderr: one
# written there (stderr: StdioCollector {, on the line or the next), or one
# declared by itself and named there (stderr: errors). Its text is read
# only as the first argument of Util.failureText (or
# Commons.Util.failureText; no other function of that name), which takes
# the reason off the program's name, on the call's line or the next when
# the call breaks there; a collector has an id for that, and reads nothing
# itself in a handler of its own (onStreamFinished, onTextChanged,
# onDataChanged). One with no id and no handler only keeps the stream out
# of the shell's log. Text cannot see every read: errors["text"] is not
# seen, nor a stderr that is no StdioCollector (a SplitParser's onRead).
#
# POSIX awk, as the test may run under mawk.
function depth(line, opened, closed) {
  opened = gsub(/\{/, "{", line)
  closed = gsub(/\}/, "}", line)
  return opened - closed
}

function report(line, what) {
  printf "%s:%d: %s\n", FILENAME, line, what
}

# A call of Util.failureText, then <after>.
function called(after) {
  return "(^|[^A-Za-z0-9_.])(Commons\\.)?Util\\.failureText\\([[:space:]]*" after
}

# Between the readings: the collectors that are a stderr, and their
# handlers.
NR != FNR && FNR == 1 {
  for (b = 1; b <= blocks; b++) {
    if (!loud[b] && !(id[b] != "" && id[b] in named)) continue
    if (id[b] != "") ids[++count] = id[b]
    n = split(at[b], lines, " ")
    for (j = 1; j <= n; j++)
      report(lines[j], "a stderr collector reads its own text: give it an id and hand its text to Util.failureText")
  }
}

/^[[:space:]]*\/\// { next }

# The first reading finds every collector, whether it is a stderr, its id
# and its handlers' lines, and the names given as a stderr.
NR == FNR {
  part = $0
  if (!inside) {
    started = 0
    if (pending && match(part, /^[[:space:]]*StdioCollector([^A-Za-z0-9_]|$)/)) started = 2
    else if (match(part, /stderr:[[:space:]]*StdioCollector([^A-Za-z0-9_]|$)/)) started = 2
    else if (match(part, /(^|[^A-Za-z0-9_.])StdioCollector[[:space:]]*\{/)) started = 1
    if (started) {
      inside = 1; level = 0; blocks++
      loud[blocks] = started == 2; at[blocks] = ""; id[blocks] = ""
      part = substr(part, RSTART); sub(/^[^{]*/, "", part)
    }
  }
  pending = $0 ~ /stderr:[[:space:]]*$/
  if (match($0, /stderr:[[:space:]]*[a-z_][A-Za-z0-9_]*[[:space:]]*($|[;}])/)) {
    given = substr($0, RSTART, RLENGTH); sub(/^stderr:[[:space:]]*/, "", given); sub(/[[:space:];}]*$/, "", given)
    named[given] = 1
  }
  if (!inside) next
  if (id[blocks] == "" && match(part, /(^|[^A-Za-z0-9_])id:[[:space:]]*[A-Za-z_][A-Za-z0-9_]*/)) {
    found = substr(part, RSTART, RLENGTH); sub(/^.*id:[[:space:]]*/, "", found)
    id[blocks] = found
  }
  if (part ~ /on(StreamFinished|TextChanged|DataChanged)([^A-Za-z0-9_]|$)/) at[blocks] = at[blocks] " " FNR
  level += depth(part)
  if (level <= 0 && part ~ /\}/) inside = 0
  next
}

# The second reads each use of their text: as Util.failureText's first
# argument, after its ( on the line, or at the start of the next line when
# the line before ends with it.
{
  for (i = 1; i <= count; i++) {
    rest = $0; first = 1
    while (match(rest, "(^|[^A-Za-z0-9_.])" ids[i] "\\.text([^A-Za-z0-9_]|$)")) {
      before = substr(rest, 1, RSTART + RLENGTH - 1)
      if (before !~ (called(ids[i] "\\.text[^A-Za-z0-9_]?$")) &&
          !(first && broken && before ~ ("^[[:space:]]*" ids[i] "\\.text[^A-Za-z0-9_]?$")))
        report(FNR, ids[i] ".text read other than as Util.failureText's first argument")
      rest = substr(rest, RSTART + RLENGTH); first = 0
    }
  }
  broken = $0 ~ called("$")
}
