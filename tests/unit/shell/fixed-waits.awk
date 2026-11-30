# The Timers in a QML test that wait a fixed time, a line each: "<file>
# <ms>", <ms> being the interval written in the Timer, or - when none is
# written there as a number (the test sets it as it starts the Timer, as a
# later(ms, next) helper does, or binds it). Run over QML files:
# awk -f fixed-waits.awk <file>...
# A Timer counts when it fires once (no `repeat: true`) and its interval is
# 100 ms or more, or not a number: a repeating one is a look (the tests'
# when(ready, what, then) looks every 50 ms until its deadline), and a
# one-shot under 100 ms only lets a turn of the event loop pass.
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

FNR == 1 { inside = 0 }

{
  line = strip($0)
  if (!inside && line ~ /(^|[^A-Za-z0-9_.])Timer[ \t]*\{/) {
    inside = 1
    depth = 0
    body = ""
    line = substr(line, match(line, /Timer[ \t]*\{/))
  }
  if (!inside) next
  body = body "\n" line
  depth += count(line, "{") - count(line, "}")
  if (depth > 0) next
  inside = 0
  if (body ~ /(^|[^A-Za-z0-9_.])repeat:[ \t]*true/) next
  ms = "-"
  if (match(body, /(^|[^A-Za-z0-9_.])interval:[ \t]*[0-9]+[ \t]*(;|\n|\}|$)/)) {
    ms = substr(body, RSTART, RLENGTH)
    sub(/^.*interval:[ \t]*/, "", ms)
    sub(/[^0-9].*$/, "", ms)
    if (ms + 0 < 100) next
  }
  print FILENAME, ms
}
