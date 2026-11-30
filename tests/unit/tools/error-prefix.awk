# The errors of a bash script that do not begin with its own name, a line
# each, "<line>: <what>". Run on one script at a time, given twice, with its
# file's name, and shipped=1 for one Nova ships (src, data, installer):
# awk -v name=<name> -v shipped=1 -f error-prefix.awk <file> <file>
#
# An error, or a warning, on stderr begins with the name of the program that
# says it, "nova-update: ...", as the Rust programs' do: the file's own name,
# whatever words ran it (nova update) and whatever ran it (pkexec, systemd).
# Text cannot see every message. It reads what echo, printf, out 2 and the
# installer's ui_error and ui_warn say, with a word in quotes first, on
# stderr: a line that says >&2, a { ...; } >&2 group, and the body of an
# error helper (die, warn, fail, err, error, usage_error), on one line or
# many. There:
#
#   - a message whose first word names a program, or says "error:" or
#     "warning:" in place of one, names this one;
#   - in what Nova ships, the message a failure ends with, the first of the
#     lines said together before it, begins with the name (${0##*/} in a
#     file that is sourced), or with "Usage:". A failure is an exit or
#     return other than 0 (a number, or a variable: exit "$code") on the
#     message's line, or standing on its own a line or two of clean-up
#     after it, before its block ends; one under a condition of its own
#     ([[ ... ]] || exit 1) is that line's. The installer's screens
#     (ui_warn, ui_error outside its die) are no such message; one that is
#     only a variable or a format ("$message", '%s\n') is not read;
#   - an error helper that says its words bare (echo "$*" >&2) is given
#     them with the name, in what Nova ships.
#
# POSIX awk, as the test may run under mawk.

function code_of(s) {
  gsub(/\\./, "", s)
  gsub(/"[^"]*"/, "\"\"", s)
  gsub(/'[^']*'/, "''", s)
  sub(/[[:space:]]#.*$/, "", s)
  return s
}

# The first message the line says, its words after the quote; "" for none.
function message(s) {
  if (!match(s, /(^|[^A-Za-z0-9_-])(echo|printf|out 2|ui_error|ui_warn)([[:space:]]+-[a-z-]*)*[[:space:]]+["\047]/)) return ""
  return substr(s, RSTART + RLENGTH)
}

# The first reading: the lines inside a { ...; } >&2 group, and inside an
# error helper, and the helpers that say their words bare.
NR == FNR {
  code = code_of($0)
  if (helper == "" && match(code, /^[[:space:]]*(die|warn|fail|err|error|usage_error)[[:space:]]*\(\)/)) {
    helper = code; indent = helper; sub(/[^[:space:]].*/, "", indent)
    sub(/^[[:space:]]*/, "", helper); sub(/[[:space:]]*\(.*/, "", helper)
    start = FNR
  }
  if (helper != "") {
    loud[FNR] = 1
    if ($0 ~ /(echo([[:space:]]+-[a-z]+)*[[:space:]]+"(\$\*|\$@|\$1|\$\{1\})"|printf([[:space:]]+--)?[[:space:]]+["\047]%s(\\n)?["\047])[^#]*>&2/ && $0 !~ /ui_(error|warn)/)
      bare[helper] = 1
    if (code ~ /\}[[:space:]]*$/ && (FNR == start || code ~ ("^" indent "\\}"))) helper = ""
    next
  }
  if (code ~ /\{[[:space:]]*$/ && code !~ /\(\)[[:space:]]*\{[[:space:]]*$/) opened[++depth] = FNR
  else if (code ~ /^[[:space:]]*\}/ && depth > 0) {
    if (code ~ /^[[:space:]]*\}[^#]*>&2/) for (i = opened[depth]; i <= FNR; i++) loud[i] = 1
    depth--
  }
  next
}

FNR == 1 { heredoc = ""; run = 0; own = name == "" ? "${0##*/}" : name }

# A failure's message without the name, from the line it begins on (one
# that names another program, or says error:, is said so above).
function nameless(at, text) {
  if (text ~ /^(nova[a-z0-9 -]*|[Ee]rror|ERROR|[Ww]arning|WARNING|fatal):/) return
  if (text !~ ("^(" name ":|\\$\\{0##\\*/\\}:|Usage:|[\"\047[:space:]]|\\\\n|$)") && text !~ /^(\$(\{[^}]*\}|[A-Za-z_][A-Za-z0-9_]*|[*@0-9])|%s)(\\n)?["\047]/)
    printf "%d: an error with no name before it: \"%s\"\n", at, substr(text, 1, 40)
}

heredoc != "" {
  text = $0; sub(/^\t+/, "", text)
  if (text == heredoc) heredoc = ""
  next
}

/^[[:space:]]*#/ { next }

{
  line = $0
  body = line; sub(/[[:space:]]#[^"\047]*$/, "", body)
  if (match(body, /(^|[^<])<<-?[[:space:]]*["\047\\]?[A-Za-z_][A-Za-z0-9_]*/)) {
    heredoc = substr(body, RSTART, RLENGTH)
    sub(/^[^<]*<<-?[[:space:]]*["\047\\]?/, "", heredoc)
  }
  stderr = line ~ />&2/ || loud[FNR] || line ~ /(^|[^A-Za-z0-9_-])ui_(error|warn)[[:space:]]/

  # A message that names a program, or says error: in place of one.
  if (stderr) {
    rest = line
    while ((said = message(rest)) != "") {
      if (match(said, /^(nova[a-z0-9 -]*|[Ee]rror|ERROR|[Ww]arning|WARNING|fatal):/)) {
        who = substr(said, 1, RLENGTH - 1)
        if (who != name) printf "%d: says \"%s:\", not \"%s:\"\n", FNR, who, own
      }
      rest = said
    }
  }

  # The message a failure ends with: the first of the lines said together
  # right before it.
  if (!shipped) next
  code = code_of(line)
  # A helper that says its words bare, given words without the name.
  if (match(line, /(^|[^A-Za-z0-9_-])(die|warn|fail|err|error|usage_error)[[:space:]]+["\047]/)) {
    called = substr(line, RSTART, RLENGTH); gsub(/^[^a-z]+|[[:space:]"\047]+$/, "", called)
    if (called in bare) nameless(FNR, substr(line, RSTART + RLENGTH))
  }
  said = message(line)
  if (line ~ /(^|[^A-Za-z0-9_-])ui_(error|warn)[[:space:]]/ && !loud[FNR]) said = ""
  # (A word in quotes, exit "$code", is "" in the code.)
  failure = "(exit|return)[[:space:]]+([1-9][0-9]*|\"\"|\\$)"
  if (stderr && said != "") {
    if (!run) { run = FNR; first = said; gap = 0 }
    if (code ~ ("(^|[^A-Za-z0-9_])" failure)) { nameless(run, first); run = 0 }
  } else if (run) {
    # After it: a failure on its own line ends it, one under a condition is
    # that line's, and so is what comes after a block opens or closes, or
    # two lines on.
    if (code ~ ("^[[:space:]]*" failure)) { nameless(run, first); run = 0 }
    else if (code ~ ("(^|[^A-Za-z0-9_])" failure) || code ~ /^[[:space:]]*(\}|;;|if|elif|else|fi|while|until|for|do|done|case|esac)([[:space:];]|$)/ || code ~ /(;;|[[:space:];](then|do|in)|\{)[[:space:]]*$/) run = 0
    else if (!(stderr && line ~ />&2/) && ++gap > 2) run = 0
  }
}
