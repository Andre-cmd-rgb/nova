# The usage errors of a bash script that are not said Nova's way, a line
# each, "<line>: <what>". Run on one script at a time, given twice:
# awk -f usage-errors.awk <file> <file>
#
# A usage error, words the program does not take, says "Usage:" and how it
# is run, or the program's name and what is wrong with the words, on stderr,
# and exits 2: 1 is for a failure. By their text:
#
#   - "usage:" in lower case, in a message, a heredoc or ${1:?usage: ...};
#   - ${1:?...}, which exits 1 for a missing word, under bash's own words
#     ("line 3: 1: parameter null or not set"); a function's own argument
#     (local name=${1:?}) is the function's, not the program's;
#   - the Usage line on stderr, or a call of a usage function that prints
#     to stderr and leaves the exit to its caller, then an exit 2 on its line
#     or the three after, before its block ends (a }, a case's ;;, fi, done,
#     esac);
#   - a word it does not take ("unknown command", "no command", "is no
#     option", "needs a value"), said through no function that exits 1 (die,
#     fail), and an exit 2 after it, or a function that exits 2.
#
# The first reading learns the functions: the exits each ends with, and
# whether a usage function (one whose name says usage) prints to stderr.
# POSIX awk, as the test may run under mawk.

# The line's code: what is quoted taken out, and a comment after it.
function code_of(s) {
  gsub(/\\./, "", s)
  gsub(/"[^"]*"/, "\"\"", s)
  gsub(/'[^']*'/, "''", s)
  sub(/[[:space:]]#.*$/, "", s)
  return s
}

function word(name) {
  return "(^|[^A-Za-z0-9_-])" name "([^A-Za-z0-9_-]|$)"
}

function block_ends(s) {
  return s ~ /(\}|;;)[[:space:]]*$/ || s ~ /^[[:space:]]*(fi|done|esac)([[:space:];]|$)/
}

# The functions <s> calls, and what they end with: "2" when each exits 2,
# "1" when one exits otherwise, "" when none exits.
function calls_exit(s,   f, said) {
  said = ""
  for (f in ends_with)
    if (s ~ word(f) && s !~ ("^[[:space:]]*" f "[[:space:]]*\\(\\)")) {
      if (ends_with[f] == "1") return "1"
      if (ends_with[f] == "2") said = "2"
    }
  return said
}

# The first exit after the line at <at>, on its line or the three after,
# before the block ends.
function follow(s, said, called) {
  called = calls_exit(s)
  if (match(s, /(^|[^A-Za-z0-9_])(exit|return)[[:space:]]+[0-9]+/)) {
    said = substr(s, RSTART, RLENGTH); sub(/^[^a-z]*/, "", said)
    if (said !~ /[[:space:]]2$/) printf "%d: %s after %s\n", at, said, after
    at = 0
  } else if (called != "") {
    if (called == "1") printf "%d: a function that exits 1 after %s\n", at, after
    at = 0
  } else if (block_ends(s) || FNR >= at + 3) {
    printf "%d: no exit 2 after %s\n", at, after
    at = 0
  }
}

# What a file it sources defines (nova-shell-config's fail, fail_usage and
# usage_error), where it defines none of its own.
BEGIN { sourced["die"] = "1"; sourced["fail"] = "1"; sourced["fail_usage"] = "2"; sourced["usage_error"] = "2" }

NR == FNR {
  if (fn == "" && match($0, /^[[:space:]]*[A-Za-z_][A-Za-z0-9_]*[[:space:]]*\(\)/)) {
    fn = substr($0, RSTART, RLENGTH); indent = fn; sub(/[^[:space:]].*/, "", indent)
    gsub(/[[:space:]()]/, "", fn)
    ends_with[fn] = ""
  }
  if (fn != "") {
    code = code_of($0)
    if (fn ~ /usage/ && code ~ />&2/) loud[fn] = 1
    rest = code
    while (match(rest, /(^|[^A-Za-z0-9_])exit([[:space:]]+[^[:space:];)}]+)?/)) {
      said = substr(rest, RSTART, RLENGTH); sub(/^[^a-z]*exit[[:space:]]*/, "", said)
      ends_with[fn] = (said == "2" && ends_with[fn] != "1") ? "2" : "1"
      rest = substr(rest, RSTART + RLENGTH)
    }
    if (code ~ /\}[[:space:]]*$/ && (code ~ /\(\)[[:space:]]*\{.*\}[[:space:]]*$/ || code ~ ("^" indent "\\}"))) fn = ""
  }
  next
}

FNR == 1 {
  heredoc = ""; at = 0; inside = ""
  for (f in sourced) if (!(f in ends_with)) ends_with[f] = sourced[f]
}

# A heredoc's text: only the case of "usage:" is read in it.
heredoc != "" {
  if ($0 ~ /(^|[^A-Za-z0-9_-])usage:/) printf "%d: usage: in lower case\n", FNR
  text = $0; sub(/^\t+/, "", text)
  if (text == heredoc) heredoc = ""
  next
}

/^[[:space:]]*#/ { next }

{
  line = $0
  code = code_of(line)
  # The code as calls are read in it: no ${...}, whose words are none.
  calls = code; gsub(/\$\{[^}]*\}/, "$x", calls)
  # A heredoc begins after this line (as tools/lint-patterns finds one).
  body = line; sub(/[[:space:]]#[^"\047]*$/, "", body)
  if (match(body, /(^|[^<])<<-?[[:space:]]*["\047\\]?[A-Za-z_][A-Za-z0-9_]*/)) {
    heredoc = substr(body, RSTART, RLENGTH)
    sub(/^[^<]*<<-?[[:space:]]*["\047\\]?/, "", heredoc)
  }

  # Inside a usage function that leaves the exit to its caller, which is
  # where it is checked.
  if (inside == "" && match(code, /^[[:space:]]*[A-Za-z_][A-Za-z0-9_]*[[:space:]]*\(\)/)) {
    name = substr(code, RSTART, RLENGTH); indent = name; sub(/[^[:space:]].*/, "", indent)
    gsub(/[[:space:]()]/, "", name)
    if (name ~ /usage/ && ends_with[name] == "") { inside = name; inside_indent = indent }
  }
  quiet = inside != ""
  if (inside != "" && code ~ /\}[[:space:]]*$/ && (code ~ /\(\)[[:space:]]*\{/ || code ~ ("^" inside_indent "\\}"))) inside = ""

  if (line ~ /(^|[^A-Za-z0-9_-])usage:/) printf "%d: usage: in lower case\n", FNR
  if (code ~ /\$\{[0-9]+:?\?/ && code !~ /^[[:space:]]*local[[:space:]]/)
    printf "%d: ${N:?} for a missing word, which exits 1: say Usage: and exit 2\n", FNR

  if (!at && !quiet && line ~ /(unknown (command|option|argument|flag)|no command|is no (command|option)|no such (command|option)|needs a value)/) {
    called = calls_exit(calls)
    if (called == "1")
      printf "%d: a word it does not take, said through a function that exits 1 (die, fail): exit 2\n", FNR
    else if (called == "") { at = FNR; after = "the word it does not take" }
  }
  if (!at && !quiet && line ~ /Usage:/ && line ~ />&2/) { at = FNR; after = "the Usage line" }
  if (!at) for (f in loud) {
    if (calls ~ word(f) && calls !~ ("^[[:space:]]*" f "[[:space:]]*\\(\\)") && ends_with[f] == "") {
      at = FNR; after = "a usage on stderr"; break
    }
  }
  if (!at) for (f in ends_with) {
    if (f ~ /usage/ && calls ~ (word(f) "[[:space:]]*>&2") && ends_with[f] == "") {
      at = FNR; after = "a usage on stderr"; break
    }
  }
  if (at) follow(calls)
}
