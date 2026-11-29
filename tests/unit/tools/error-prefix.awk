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
#   - in what Nova ships, the message a failure ends with (an exit or
#     return other than 0 on its line or the next), the first of the lines
#     said together before it, begins with the name (${0##*/} in a file
#     that is sourced), or with "Usage:"; the installer's screens (ui_warn,
#     ui_error outside its die) are no such message; one that is only a
#     variable or a format ("$message", '%s\n') is not read.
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
# error helper.
NR == FNR {
  code = code_of($0)
  if (helper == "" && match(code, /^[[:space:]]*(die|warn|fail|err|error|usage_error)[[:space:]]*\(\)/)) {
    helper = code; indent = helper; sub(/[^[:space:]].*/, "", indent)
    start = FNR
  }
  if (helper != "") {
    loud[FNR] = 1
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

FNR == 1 { heredoc = ""; run = 0 }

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
        if (who != name) printf "%d: says \"%s:\", not \"%s:\"\n", FNR, who, name
      }
      rest = said
    }
  }

  # The message a failure ends with: the first of the lines said together
  # right before it.
  if (!shipped) next
  said = message(line)
  if (line ~ /(^|[^A-Za-z0-9_-])ui_(error|warn)[[:space:]]/ && !loud[FNR]) said = ""
  ends = code_of(line) ~ /(^|[^A-Za-z0-9_])(exit|return)[[:space:]]+[1-9][0-9]*/
  if (stderr && said != "") {
    if (!run) { run = FNR; first = said }
  } else if (!ends && !(stderr && line ~ />&2/)) {
    run = 0
  }
  if (run && ends) {
    if (first !~ ("^(" name ":|\\$\\{0##\\*/\\}:|Usage:|[\"\047[:space:]]|\\\\n|$)") && first !~ /^(\$(\{[^}]*\}|[A-Za-z_][A-Za-z0-9_]*|[*@0-9])|%s)(\\n)?["\047]/)
      printf "%d: an error with no name before it: \"%s\"\n", run, substr(first, 1, 40)
    run = 0
  }
}
