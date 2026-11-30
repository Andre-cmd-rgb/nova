# The checks in a bats test that cannot fail it, a line each: "<file>:<line>:
# <kind>". Run over bats files: awk -f silent-checks.awk <file>...
# Bats runs a test under set -e, and a test fails on a command that fails,
# or on its last one. Set -e skips a failure on the left of && (a && b
# fails only when b does) and one under ! (! a never ends the shell), so in
# the middle of a test
#   and    a statement with && in it, and no || after its last one:
#          [ "$status" -eq 1 ] && [[ $output … ]] passes whatever the status
#          is (a && b || skip takes a failure of either)
#   not    a statement that is a ! command: ! grep -q … passes whatever grep
#          finds (`fails grep -q …`, test_helper.bash, fails it)
# A file is read as bash reads it, its @test lines as the tests' braces:
# what is in quotes, a $( ), <( ), ${ }, [[ ]], (( )), a heredoc or a
# comment is not the test's code, and what is inside an if, a loop, a case,
# a { } or ( ) group or a function the test defines is left alone, as is the
# test's last statement, whose status is the test's. `run ! cmd` is run's.
# POSIX awk, as the test may run under mawk.

BEGIN { MARK = sprintf("%c", 1) }

# ---- the lexer: a file with only its code left, the rest blanked (a word
# in quotes becomes X); a line break inside what is blanked is a \v, so that
# the line count stays right and nothing ends there; an @test line is MARK.

function push(kind) { ctx[++top] = kind; parens[top] = 0 }

function atWordStart() {
  return out == "" || substr(out, length(out), 1) ~ /[ \t\n\v;&|(){}]/
}

# At the start of a line of the file's own code: its @test line, if it is
# one, taken whole. Returns where it ends.
function testLine(text, i,   end, line) {
  end = index(substr(text, i), "\n")
  line = end ? substr(text, i, end - 1) : substr(text, i)
  if (line !~ /^@test .*\{[ \t]*$/) return 0
  out = out MARK
  return i + length(line) - 1
}

function skeleton(text,   i, c, n, len, word, kind, at) {
  out = ""
  top = 0
  push("c")
  heredocs = 0
  len = length(text)
  for (i = 1; i <= len; i++) {
    if (top == 1 && (i == 1 || substr(text, i - 1, 1) == "\n") && substr(text, i, 6) == "@test ") {
      at = testLine(text, i)
      if (at) { i = at; continue }
    }
    c = substr(text, i, 1)
    n = substr(text, i + 1, 1)
    kind = ctx[top]
    if (c == "\n") {
      if ((kind == "c" || kind == "p") && heredocs > 0) i = skipHeredocs(text, i)
      else out = out (top == 1 ? "\n" : "\v")
      continue
    }
    if (kind == "s") { if (c == "\047") top--; continue }
    if (kind == "D" || kind == "d" || kind == "b") {
      if (c == "\\") { i++; if (n == "\n") out = out "\v"; continue }
      if ((kind == "D" && c == "\047") || (kind == "d" && c == "\"") || (kind == "b" && c == "`")) { top--; continue }
      if (kind == "d" && c == "$" && n == "(") { i++; if (substr(text, i + 1, 1) == "(") { i++; push("a") } else push("p"); continue }
      if (kind == "d" && c == "$" && n == "{") { i++; push("e"); continue }
      if (kind == "d" && c == "`") { push("b"); continue }
      continue
    }
    if (kind == "x") {
      if (c == "\\") { i++; continue }
      if (c == "]" && n == "]") { i++; top--; continue }
      if (c == "\047") { push("s"); continue }
      if (c == "\"") { push("d"); continue }
      if (c == "$" && n == "(") { i++; push("p"); continue }
      if (c == "$" && n == "{") { i++; push("e"); continue }
      continue
    }
    if (kind == "a") {
      if (c == "(") { parens[top]++; continue }
      if (c == ")") {
        if (parens[top] > 0) { parens[top]--; continue }
        if (n == ")") i++
        top--
      }
      continue
    }
    if (kind == "e") {
      if (c == "\\") { i++; continue }
      if (c == "}") { top--; continue }
      if (c == "\047") { push("s"); continue }
      if (c == "\"") { push("d"); continue }
      if (c == "$" && n == "(") { i++; push("p"); continue }
      if (c == "$" && n == "{") { i++; push("e"); continue }
      continue
    }
    # Code: the file's own (c), or a $( )'s or <( )'s (p), whose ) ends it.
    if (c == "\\") { i++; if (top == 1) out = out (n == "\n" ? "\v" : "X"); continue }
    if (c == "\047") { push("s"); if (top == 2) out = out "X"; continue }
    if (c == "$" && n == "\047") { i++; push("D"); if (top == 2) out = out "X"; continue }
    if (c == "\"") { push("d"); if (top == 2) out = out "X"; continue }
    if (c == "`") { push("b"); if (top == 2) out = out "X"; continue }
    if ((c == "$" || c == "<" || c == ">") && n == "(") {
      i++
      if (c == "$" && substr(text, i + 1, 1) == "(") { i++; push("a") } else push("p")
      if (top == 2) out = out "X"
      continue
    }
    if (c == "$" && n == "{") { i++; push("e"); if (top == 2) out = out "X"; continue }
    if (c == "<" && n == "<" && substr(text, i + 2, 1) == "<") { i += 2; if (top == 1) out = out "<<<"; continue }
    if (c == "<" && n == "<") {
      i += 2
      if (substr(text, i, 1) == "-") i++
      while (substr(text, i, 1) ~ /[ \t]/) i++
      word = ""
      while (i <= len && substr(text, i, 1) !~ /[ \t\n;&|<>()]/) {
        c = substr(text, i, 1)
        if (c != "\047" && c != "\"" && c != "\\") word = word c
        i++
      }
      i--
      heredoc[++heredocs] = word
      if (top == 1) out = out "<<X"
      continue
    }
    if (kind == "p") {
      if (c == "#" && substr(text, i - 1, 1) ~ /[ \t\n]/) {
        while (i < len && substr(text, i + 1, 1) != "\n") i++
      } else if (c == "(") parens[top]++
      else if (c == ")") { if (parens[top] > 0) parens[top]--; else top-- }
      continue
    }
    # The file's own code from here.
    if (c == "#" && atWordStart()) {
      while (i < len && substr(text, i + 1, 1) != "\n") i++
      continue
    }
    if (c == "[" && n == "[" && atWordStart() && substr(text, i + 2, 1) ~ /[ \t]/) { i++; push("x"); out = out "X"; continue }
    if (c == "(" && n == "(" && atWordStart()) { i++; push("a"); out = out "X"; continue }
    out = out c
  }
  return out
}

# Past the heredocs opened on the line ending at <i>: each one's lines, to
# the one that is its word alone (tabs before it, for <<-), each a \v.
# Returns where the last one's last line ends.
function skipHeredocs(text, i,   h, start, end, line, len) {
  len = length(text)
  out = out (top == 1 ? "\n" : "\v")
  for (h = 1; h <= heredocs; h++) {
    while (i < len) {
      start = i + 1
      end = index(substr(text, start), "\n")
      if (end == 0) { line = substr(text, start); i = len } else { line = substr(text, start, end - 1); i = start + end - 1 }
      out = out "\v"
      sub(/^\t+/, "", line)
      if (line == heredoc[h]) break
    }
  }
  heredocs = 0
  return i
}

# ---- the reader: the skeleton's tokens, a test's statements as bash
# splits them, each test's checked as its brace closes

# Whether a token is at a test's own level, outside anything it opened.
function level() { return inTest && depth == 1 }

function statementEnds() {
  if (stmtWords > 0) {
    stmts++
    stmtLine[stmts] = stmtStart
    stmtAnd[stmts] = curAnd
    stmtNot[stmts] = curNot
    stmtCompound[stmts] = curCompound
  }
  stmtWords = 0
  curAnd = 0
  curNot = 0
  curCompound = 0
  cmdpos = 1
}

# The last statement's status is the test's.
function testEnds(   k) {
  for (k = 1; k < stmts; k++) {
    if (stmtCompound[k]) continue
    if (stmtNot[k]) print file ":" stmtLine[k] ": not"
    else if (stmtAnd[k]) print file ":" stmtLine[k] ": and"
  }
  stmts = 0
  inTest = 0
}

function opens(kind) {
  if (level() && (stmtWords == 1 || funcDef)) curCompound = 1
  stack[++depth] = kind
  funcDef = 0
  lastWord = ""
}

function token(t, line) {
  if (t == MARK) {
    stack[++depth] = "T"
    inTest = 1
    stmts = 0
    stmtWords = 0
    cmdpos = 1
    return
  }
  if (t == "}" && cmdpos && stack[depth] == "T") {
    if (level()) statementEnds()
    depth--
    testEnds()
    cmdpos = 1
    return
  }
  if (t == "\n" || t == ";" || t == "&" || t == ";;") {
    if (t == "\n" && afterOp) return
    if (level()) statementEnds()
    cmdpos = 1
    afterOp = 0
    return
  }
  if (level() && stmtWords == 0) {
    stmtStart = line
    if (t == "!") curNot = 1
  }
  afterOp = 0
  if (level()) stmtWords++
  if (t == "&&" || t == "||" || t == "|" || t == "|&") {
    # A failure left of && is skipped unless an || after it takes it.
    if (level() && t == "&&") curAnd = 1
    if (level() && t == "||") curAnd = 0
    afterOp = 1
    cmdpos = 1
    return
  }
  if (t == "(") {
    if (lastWord != "" && !cmdpos) { funcDef = 1; return }
    opens("(")
    cmdpos = 1
    return
  }
  if (t == ")") {
    if (funcDef) { if (level()) curCompound = 1; cmdpos = 1; return }
    if (depth > 0 && stack[depth] == "(") depth--
    # A case's pattern ends at its ), and a command comes after it.
    cmdpos = (stack[depth] == "case")
    return
  }
  if (cmdpos) {
    if (t == "!") return
    if (t == "if" || t == "case") { opens(t); cmdpos = 0; return }
    if (t == "while" || t == "until" || t == "for" || t == "select") { opens("loop"); cmdpos = 0; return }
    if (t == "{") { opens("{"); cmdpos = 1; return }
    if (t == "function") { if (level() && stmtWords == 1) curCompound = 1; funcDef = 1; lastWord = ""; cmdpos = 0; return }
    if ((t == "fi" && stack[depth] == "if") || (t == "done" && stack[depth] == "loop") || (t == "esac" && stack[depth] == "case") || (t == "}" && stack[depth] == "{")) {
      depth--
      cmdpos = 0
      return
    }
    if (t == "then" || t == "do" || t == "else" || t == "elif") { cmdpos = 1; return }
  }
  # A loop's do after its words; a case's in.
  if (t == "do" && stack[depth] == "loop") { cmdpos = 1; return }
  if (t == "in" && stack[depth] == "case") { cmdpos = 0; return }
  # function name {: the brace comes as a command would.
  if (funcDef && lastWord == "") { lastWord = t; cmdpos = 1; return }
  funcDef = 0
  lastWord = t
  cmdpos = 0
}

function read(sk,   i, c, len, line, w, op) {
  depth = 0
  inTest = 0
  stmts = 0
  stmtWords = 0
  curAnd = curNot = curCompound = 0
  cmdpos = 1
  afterOp = 0
  funcDef = 0
  lastWord = ""
  line = 1
  len = length(sk)
  w = ""
  for (i = 1; i <= len; i++) {
    c = substr(sk, i, 1)
    if (c ~ /[ \t\v\n;&|()<>]/ || c == MARK) {
      if (w != "") { token(w, line); w = "" }
      if (c == MARK) { token(MARK, line); continue }
      if (c == "\v") { line++; continue }
      if (c == "\n") { token("\n", line); line++; continue }
      if (c == " " || c == "\t") continue
      op = c
      if (c == "&" && substr(sk, i + 1, 1) == "&") { op = "&&"; i++ }
      else if (c == "&" && substr(sk, i + 1, 1) == ">") { while (substr(sk, i + 1, 1) ~ /[<>&|-]/) i++; continue }
      else if (c == "|" && substr(sk, i + 1, 1) == "|") { op = "||"; i++ }
      else if (c == "|" && substr(sk, i + 1, 1) == "&") { op = "|&"; i++ }
      else if (c == ";" && substr(sk, i + 1, 1) == ";") { op = ";;"; i++ }
      else if (c == "<" || c == ">") { while (substr(sk, i + 1, 1) ~ /[<>&|-]/) i++; continue }
      token(op, line)
      continue
    }
    w = w c
  }
  if (w != "") token(w, line)
}

FNR == 1 && NR > 1 { read(skeleton(text)); text = "" }
FNR == 1 { file = FILENAME }
{ text = text $0 "\n" }
END { if (NR > 0) read(skeleton(text)) }
