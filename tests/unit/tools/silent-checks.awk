# The checks in a bats test that cannot fail it, a line each: "<file>:<line>:
# <kind>". Run over bats files: awk -f silent-checks.awk <file>...
# Bats runs a test under set -e, and a test fails on a command that fails,
# or on its last one. Set -e skips a failure on the left of && (a && b
# fails only when b does) and one under ! (! a never ends the shell), so in
# the middle of a test, and anywhere in the body of an if, a case, a { }
# group or a loop (a loop's last statement counts on its last turn alone)
#   and    a statement with && in it: [ "$status" -eq 1 ] && [[ $output … ]]
#          passes whatever the status is
#   not    a statement that is a ! command: ! grep -q … passes whatever grep
#          finds (`fails grep -q …`, test_helper.bash, fails it)
# Not a check: an && followed by a jump, a skip or a variable set ([ -e "$f"
# ] && continue, [[ … ]] && found=1), and a failure an || takes to a skip,
# a failure or a jump (|| skip, needs, fail, false, return, exit, continue,
# break; not || true or || echo). needs is test_helper.bash's skip, which
# fails under NOVA_STRICT_TESTS.
# Nor can a test that does less where a tool is missing, and passes so:
#   probe  an if, an elif or a loop whose condition looks for a tool
#          (command -v, type, which, hash; not under !): where the tool is
#          missing what it guards does not run, and CI, which may lack it,
#          passes the test unseen (`command -v X >/dev/null || needs X`)
#   return a return or an exit that ends a test as a pass: return 0, exit 0,
#          or one with no status that no || leads to (`|| return 0` passed
#          what never ran)
# A file is read as bash reads it, its @test lines as the tests' braces:
# what is in quotes, a $( ), <( ), ${ }, [[ ]], (( )), a heredoc or a
# comment is not the test's code. Left alone: an if's or a loop's
# condition (but for a probe), a function the test defines, `run ! cmd`
# (run's), the last statement of a test or of a ( ) subshell, whose status
# is the test's or the subshell's (set -e ends a test on a subshell that
# fails), and an exit in a subshell, which ends that alone.
# With -v list=skips it prints instead each skip and needs that is a
# command of a file's code, in a test or not (setup, a helper, a .bash
# file), and where it is: "<file>:<line>: <skip|needs> <where>", where is
# @test in a test's own code, <name>() in a function's (a function a test
# defines too), and - outside both. For tests/unit/tools/workflows.bats,
# which lets a skip run in CI only where it says why, and counts the tests
# it skips: one in a test, every test of the file in setup or setup_file.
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
  if (line !~ /^@test .*\{[ \t]*(#.*)?$/) return 0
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
      if (c == "\\") { i++; if (n == "\n") out = out "\v"; continue }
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
      if (c == "\\") { i++; if (n == "\n") out = out "\v"; continue }
      if (c == "}") { top--; continue }
      if (c == "\047") { push("s"); continue }
      if (c == "\"") { push("d"); continue }
      if (c == "$" && n == "(") { i++; push("p"); continue }
      if (c == "$" && n == "{") { i++; push("e"); continue }
      continue
    }
    # Code: the file's own (c), or a $( )'s or <( )'s (p), whose ) ends it.
    if (c == "\\") { i++; if (n == "\n") out = out "\v"; else if (top == 1) out = out "X"; continue }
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

# ---- the reader: the skeleton's tokens, each statement as bash splits it,
# kept at its own depth. Checked: a test's own statements (mode T), those in
# the bodies of its ifs, loops, cases and { } groups (body), and those in a
# ( ) subshell (sub). Not: an if's or a loop's condition, a for's words, a
# case's patterns (cond, off), a function the test defines, or anything
# outside a test.

function checked(d) { return mode[d] == "T" || mode[d] == "body" || mode[d] == "sub" }

function reset(d) {
  sw[d] = 0; sAnd[d] = 0; sNot[d] = 0; sComp[d] = 0; sGuard[d] = 0; sAfter[d] = ""; sStart[d] = 0
}

# What comes after && or || that makes the failure on its left no check's:
# after &&, a step taken only when it holds (a jump, a skip, or a variable
# set); after ||, a failure taken on purpose (a skip, a failure, a jump).
function guards(t) { return t ~ /^(continue|break|return|exit|skip|needs)$/ || t ~ /^[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?\+?=/ }
function handles(t) { return t ~ /^(skip|needs|fail|false|return|exit|continue|break)$/ }

# A token that ends a command: what comes after a return with no status.
function ends(t) { return t == "\n" || t == ";" || t == ";;" || t == "&" || t == "&&" || t == "||" || t == "|" || t == "|&" || t == ")" || t == "}" }

# A finding, kept until its test ends, which prints them in line order.
function found(line, kind) { nf++; fLine[nf] = line; fKind[nf] = kind }

function statementEnds(d,   kind) {
  if (inTest && sw[d] > 0) {
    kind = ""
    if (!sComp[d]) kind = sNot[d] ? "not" : (sAnd[d] && !sGuard[d]) ? "and" : ""
    # A test's own statements wait for its end: the last one's status is
    # the test's. So does a subshell's, whose status is its last one's (and
    # set -e ends a test on a subshell that fails). One in another body is
    # silent wherever it is: a loop's last one counts on its last turn alone.
    if (mode[d] == "T") { stmts++; stmtLine[stmts] = sStart[d]; stmtKind[stmts] = kind }
    else if (mode[d] == "sub") {
      if (pKind[d] != "") found(pLine[d], pKind[d])
      pLine[d] = sStart[d]; pKind[d] = kind
    }
    else if (mode[d] == "body" && kind != "") found(sStart[d], kind)
  }
  reset(d)
}

function testEnds(   k, j, l, x) {
  for (k = 1; k < stmts; k++) if (stmtKind[k] != "") found(stmtLine[k], stmtKind[k])
  for (k = 2; k <= nf; k++) {
    l = fLine[k]; x = fKind[k]
    for (j = k - 1; j >= 1 && fLine[j] > l; j--) { fLine[j + 1] = fLine[j]; fKind[j + 1] = fKind[j] }
    fLine[j + 1] = l; fKind[j + 1] = x
  }
  if (list == "") for (k = 1; k <= nf; k++) print file ":" fLine[k] ": " fKind[k]
  nf = 0
  stmts = 0
  inTest = 0
}

function opens(kind,   parent, fdef) {
  parent = depth
  if (sw[parent] == 1 || funcDef) sComp[parent] = 1
  fdef = funcDef
  depth++
  stack[depth] = kind
  # Whose code it is: a function's, by the name before its ( ), or its
  # parent's.
  where[depth] = fdef ? lastWord "()" : where[parent]
  reset(depth)
  pc[depth] = !fdef && checked(parent)
  if (fdef) mode[depth] = "off"
  else if (kind == "if" || kind == "loop") mode[depth] = "cond"
  else if (kind == "case") mode[depth] = "off"
  else if (kind == "(") mode[depth] = pc[depth] ? "sub" : "off"
  else mode[depth] = pc[depth] ? "body" : "off"
  pKind[depth] = ""
  funcDef = 0
  lastWord = ""
}

# A subshell's last statement, held back, is its status: not reported.
function closes() {
  statementEnds(depth)
  pKind[depth] = ""
  if (depth > 0) depth--
}

function token(t, line,   first) {
  # A skip or needs listed once the next token shows it is no function's
  # name (needs() { ...).
  if (pending != "" && t != "(") print pending
  pending = ""
  # What the word after a command or a return shows it to be.
  if (probeLine) { if (t == "-v" || t == "-V") found(probeLine, "probe"); probeLine = 0 }
  if (retLine) {
    if (t == "0" || (!retAfterOr && ends(t))) found(retLine, "return")
    retLine = 0
  }
  # A command's first word: also the one after if, while or until, and
  # after a ! there, where the reader keeps cmdpos off.
  first = cmdpos || condFirst
  condFirst = 0
  if (t == MARK) {
    depth++
    stack[depth] = "T"
    mode[depth] = "T"
    where[depth] = "@test"
    reset(depth)
    inTest = 1
    stmts = 0
    nf = 0
    cmdpos = 1
    afterOp = 0
    return
  }
  if (t == "}" && cmdpos && stack[depth] == "T") {
    statementEnds(depth)
    depth--
    testEnds()
    cmdpos = 1
    return
  }
  if (t == "\n" || t == ";" || t == "&" || t == ";;") {
    if (t == "\n" && afterOp) return
    statementEnds(depth)
    # A case's next pattern, after ;;.
    if (t == ";;" && stack[depth] == "case") mode[depth] = "off"
    cmdpos = 1
    afterOp = 0
    return
  }
  if (t == "&&" || t == "||" || t == "|" || t == "|&") {
    # A failure left of && is skipped, unless an || after it takes it to a
    # skip or a failure.
    if (t == "&&") sAnd[depth] = 1
    sAfter[depth] = (t == "&&" || t == "||") ? t : ""
    afterOp = 1
    cmdpos = 1
    return
  }
  if (t == ")") {
    if (funcDef) { sComp[depth] = 1; cmdpos = 1; return }
    if (stack[depth] == "(") { closes(); cmdpos = 0; return }
    # A case's pattern ends at its ), and its body comes after it.
    if (stack[depth] == "case") { reset(depth); mode[depth] = pc[depth] ? "body" : "off"; cmdpos = 1; return }
    cmdpos = 0
    return
  }
  if (cmdpos && ((t == "fi" && stack[depth] == "if") || (t == "done" && stack[depth] == "loop") || (t == "esac" && stack[depth] == "case") || (t == "}" && stack[depth] == "{"))) {
    closes()
    cmdpos = 0
    return
  }
  if (cmdpos && (t == "then" || t == "else") && stack[depth] == "if") { mode[depth] = pc[depth] ? "body" : "off"; return }
  if (cmdpos && t == "elif" && stack[depth] == "if") { mode[depth] = "cond"; return }
  # A loop's do, after its condition or its words.
  if (t == "do" && stack[depth] == "loop" && mode[depth] == "cond") { mode[depth] = pc[depth] ? "body" : "off"; cmdpos = 1; return }
  if (t == "in" && stack[depth] == "case" && mode[depth] == "off") return

  # A word of a command, or a command that opens something.
  if (list == "skips" && cmdpos && (t == "skip" || t == "needs")) pending = file ":" line ": " t " " where[depth]
  if (sw[depth] == 0) {
    sStart[depth] = line
    if (t == "!") sNot[depth] = 1
  }
  sw[depth]++
  afterOp = 0
  if (sAfter[depth] == "&&") sGuard[depth] = guards(t)
  if (sAfter[depth] == "||" && handles(t)) { sAnd[depth] = 0; sNot[depth] = 0; sGuard[depth] = 0 }
  if (inTest && first) {
    if (t == "!") { bang = 1; condFirst = !cmdpos }
    else {
      if (!bang && mode[depth] == "cond" && pc[depth]) {
        if (t == "command") probeLine = line
        else if (t == "type" || t == "which" || t == "hash") found(line, "probe")
      }
      if ((t == "return" || t == "exit") && (mode[depth] == "T" || mode[depth] == "body")) {
        retLine = line
        retAfterOr = sAfter[depth] == "||"
      }
      bang = 0
    }
  }
  sAfter[depth] = ""
  if (t == "(") {
    if (funcDef) return
    if (lastWord != "" && !cmdpos) { funcDef = 1; return }
    opens("(")
    cmdpos = 1
    return
  }
  if (cmdpos) {
    if (t == "!") return
    if (t == "if" || t == "case") { opens(t); cmdpos = 0; condFirst = t == "if"; return }
    if (t == "while" || t == "until" || t == "for" || t == "select") { opens("loop"); cmdpos = 0; condFirst = t == "while" || t == "until"; return }
    if (t == "{") { opens("{"); cmdpos = 1; return }
    if (t == "function") { if (sw[depth] == 1) sComp[depth] = 1; funcDef = 1; lastWord = ""; cmdpos = 0; return }
  }
  # function name {: the brace comes as a command would.
  if (funcDef && lastWord == "") { lastWord = t; cmdpos = 1; return }
  funcDef = 0
  lastWord = t
  cmdpos = 0
}

function read(sk,   i, c, len, line, w, op) {
  depth = 0
  stack[0] = "c"
  mode[0] = "off"
  where[0] = "-"
  reset(0)
  inTest = 0
  stmts = 0
  nf = 0
  cmdpos = 1
  afterOp = 0
  funcDef = 0
  lastWord = ""
  condFirst = 0
  bang = 0
  probeLine = 0
  retLine = 0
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
  if (pending != "") print pending
  pending = ""
}

FNR == 1 && NR > 1 { read(skeleton(text)); text = "" }
FNR == 1 { file = FILENAME }
{ text = text $0 "\n" }
END { if (NR > 0) read(skeleton(text)) }
