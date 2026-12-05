# The Timers in a QML test that wait a fixed time, a line each: "<file>
# <ms>", <ms> being the interval written in the Timer, or - when none is
# written there as a number (the test sets it as it starts the Timer, as a
# later(ms, next) helper does, or binds it). Run over QML files:
# awk -f fixed-waits.awk <file>...
# A Timer counts when it fires once (no `repeat: true`) and its interval is
# 100 ms or more, or not a number: a repeating one is a look (the tests'
# when(ready, what, then) looks every 50 ms until its deadline), and a
# one-shot under 100 ms only lets a turn of the event loop pass.
# So does a look that waits a fixed time, on a line of its own: one that
# returns until a clock or a count of looks runs out, with no condition of
# the test's beside it (`if (Date.now() - since < 500) return`, "<file>
# 500"; `if (++tries < 10) return`, "<file> 10 looks"; or with `||`), and a
# wait for a condition that never holds (`when(() => false, 5000, next)`,
# "<file> 5000", or "-" with no number). One with `&&` is a deadline: it
# goes on as soon as the test's condition holds.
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

# A look on <line> that waits a fixed time, printed as above.
function looked(line,   cond, wait) {
  if (match(line, /(^|[^A-Za-z0-9_.])if[ \t]*\(.*\)[ \t]*return/)) {
    cond = substr(line, RSTART, RLENGTH)
    if (cond !~ /&&/) {
      if (match(cond, /Date\.now\(\)[ \t]*-[ \t]*[A-Za-z_][A-Za-z0-9_.]*[ \t]*<=?[ \t]*[0-9]+/)) {
        wait = substr(cond, RSTART, RLENGTH)
        sub(/^.*<=?[ \t]*/, "", wait)
        print FILENAME, wait
      } else if (match(cond, /\+\+[A-Za-z_][A-Za-z0-9_.]*[ \t]*<=?[ \t]*[0-9]+/)) {
        wait = substr(cond, RSTART, RLENGTH)
        sub(/^.*<=?[ \t]*/, "", wait)
        print FILENAME, wait " looks"
      }
    }
  }
  if (match(line, /\([ \t]*\)[ \t]*=>[ \t]*false[ \t]*,[ \t]*[0-9]*/)) {
    wait = substr(line, RSTART, RLENGTH)
    sub(/^.*,[ \t]*/, "", wait)
    print FILENAME, (wait == "" ? "-" : wait)
  }
}

FNR == 1 { inside = 0 }

{
  line = strip($0)
  looked(line)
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
