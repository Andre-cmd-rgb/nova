# What a QML file does with a command's stderr other than hand it to
# Util.failureText, a line each, "<file>:<line>: <what>". Run on one file at
# a time, given twice: awk -f failure-text.awk <file> <file>
#
# A command's stderr is a StdioCollector given as a Process's stderr. Its
# text is read only as failureText's first argument (Util.failureText,
# Commons.Util.failureText), which takes the reason off the program's name,
# on the call's line or the next when the call breaks there; a collector
# has an id for that, and reads nothing itself in a handler of its own
# (onStreamFinished, onTextChanged, onDataChanged). One with no id and no
# handler only keeps the stream out of the shell's log.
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

/^[[:space:]]*\/\// { next }

# The first reading finds the collectors and their ids.
NR == FNR {
  if (!inside && $0 ~ /stderr:[[:space:]]*StdioCollector/) {
    inside = 1; level = 0
    sub(/.*stderr:[[:space:]]*StdioCollector/, "")
  }
  if (!inside) next
  if (match($0, /id:[[:space:]]*[A-Za-z_][A-Za-z0-9_]*/)) {
    found = substr($0, RSTART, RLENGTH); sub(/id:[[:space:]]*/, "", found)
    ids[++count] = found
  }
  if ($0 ~ /on(StreamFinished|TextChanged|DataChanged)([^A-Za-z0-9_]|$)/)
    report(FNR, "a stderr collector reads its own text: give it an id and hand its text to Util.failureText")
  level += depth($0)
  if (level <= 0 && $0 ~ /\}/) inside = 0
  next
}

# The second reads each use of their text: as failureText's first
# argument, after its ( on the line, or at the start of the next line when
# the line before ends with it.
{
  for (i = 1; i <= count; i++) {
    rest = $0; first = 1
    while (match(rest, "(^|[^A-Za-z0-9_.])" ids[i] "\\.text([^A-Za-z0-9_]|$)")) {
      before = substr(rest, 1, RSTART + RLENGTH - 1)
      if (before !~ "failureText\\([[:space:]]*" ids[i] "\\.text[^A-Za-z0-9_]?$" &&
          !(first && broken && before ~ ("^[[:space:]]*" ids[i] "\\.text[^A-Za-z0-9_]?$")))
        report(FNR, ids[i] ".text read other than as Util.failureText's first argument")
      rest = substr(rest, RSTART + RLENGTH); first = 0
    }
  }
  broken = $0 ~ /failureText\([[:space:]]*$/
}
