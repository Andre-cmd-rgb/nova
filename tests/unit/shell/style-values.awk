# The places in the shell's QML that write again a size, a corner or a time
# Style gives (src/shell/Commons/Style.qml), a line each:
# "<file>:<line>: <kind>: <what to take instead>". Run over QML files:
# awk -f style-values.awk <file>...
#
#   type    a font's pixel size as a number, or a letter spacing
#   corner  a corner of some pixels as a number, or one kept at least or
#           at most a number (Math.max(4, Style.cornerRadius))
#   size    a length of 2 px or more as a number: a width, a height, a
#           margin, a padding, a gap, a border; it would not grow with the
#           type and the spacing scale. Also such a length that adds or takes
#           a number (words.implicitWidth + 20), picks one of two numbers
#           (current ? 2 : 1), or is kept at least or at most one, from
#           10 px (Math.max(54, ...)); and a bar panel's width of its own
#           (wantWidth: Style.space(320)) where the class's would do.
#           Numbers inside Style.space() and Style.barSize() are scaled,
#           and left alone
#   motion  an animation's time as a number, a control's fade's too; a
#           time of nought, or a key of a JavaScript object, is no animation
#   frame   a floating card's frame (Border.surfaceSpec, popupSpec) of a
#           width of its own
#   pill    the pill's sizes or its face (pill-padding, pill-row-height,
#           pill-gap, the popups' background at 0.97) outside Ui/Pill.qml,
#           or a pop-up at the bottom of the screen (Bottom.claim) in a file
#           that draws no Pill: the OSD's volume card was once twice the
#           dictation's pill, each sized by itself
#
# Commons/Style.qml, where the values are, is not read. A line with
# `// style-values: <why>` at its end, or under a comment line
# that says it, is meant. Strings and comments are left out; a Border call
# is read to its closing parenthesis, over lines; the braces are followed,
# to tell a QML object's `duration:` from a JavaScript object's. POSIX awk,
# as the test may run under mawk.

function strip(line) {
  gsub(/\\./, "", line)
  gsub(/"[^"]*"/, "\"\"", line)
  gsub(/'[^']*'/, "''", line)
  sub(/\/\/.*/, "", line)
  return line
}

function count(text, what,   copy) {
  copy = text
  return gsub(what, "", copy)
}

function report(at, kind, what) {
  printf "%s:%d: %s: %s\n", FILENAME, at, kind, what
}

# The number <name> is set to on <line>, alone ("name: 12", up to the end
# of the line, a ; or a }); "" if it is set to anything else.
function number(line, name,   rest) {
  if (!match(line, "(^|[^A-Za-z0-9_.])" name "[ \t]*:[ \t]*")) return ""
  rest = substr(line, RSTART + RLENGTH)
  if (rest !~ /^-?[0-9]+(\.[0-9]+)?[ \t]*($|[;}])/) return ""
  match(rest, /^-?[0-9]+(\.[0-9]+)?/)
  return substr(rest, 1, RLENGTH) + 0
}

# <value> with each Style.space(...) and Style.barSize(...) as an S: the
# numbers in them are scaled.
function unscaled(value,   out, at, depth, c) {
  out = ""
  while (match(value, /Style\.(space|barSize)\(/)) {
    out = out substr(value, 1, RSTART - 1) "S"
    at = RSTART + RLENGTH
    depth = 1
    while (at <= length(value) && depth > 0) {
      c = substr(value, at, 1)
      if (c == "(") depth++
      else if (c == ")") depth--
      at++
    }
    value = substr(value, at)
  }
  return out value
}

# What a size-ish property (a name that ends in Width, Height, Size, Margin,
# Padding, Spacing, Radius or Offset) on <line> is set to; "" if there is
# none on it.
function sizeValue(line) {
  if (!match(line, /(^|[^A-Za-z0-9_])[A-Za-z_.]*([wW]idth|[hH]eight|[sS]ize|[mM]argins?|[pP]adding|[sS]pacing|[rR]adius|Offset)[ \t]*:[ \t]*/))
    return ""
  return unscaled(substr(line, RSTART + RLENGTH))
}

# Whether <value> adds or takes a number of 2 or more (x + 20, w - 2), not
# one that multiplies (2 * gap) or a minus sign (-2).
function plusNumber(value,   rest, n) {
  rest = value
  while (match(rest, /[A-Za-z0-9_)\]][ \t]*[-+][ \t]*[0-9]+(\.[0-9]+)?/)) {
    n = substr(rest, RSTART, RLENGTH)
    rest = substr(rest, RSTART + RLENGTH)
    if (rest ~ /^[ \t]*[*\/.]/) continue
    sub(/^.*[-+][ \t]*/, "", n)
    if (n + 0 >= 2) return 1
  }
  return 0
}

# Whether <value> picks one of two numbers, one of them 2 or more.
function twoNumbers(value,   pick, a, b) {
  if (!match(value, /\?[ \t]*-?[0-9]+(\.[0-9]+)?[ \t]*:[ \t]*-?[0-9]+(\.[0-9]+)?/)) return 0
  pick = substr(value, RSTART + 1, RLENGTH - 1)
  split(pick, a, ":")
  a[1] += 0; a[2] += 0
  return a[1] >= 2 || a[1] <= -2 || a[2] >= 2 || a[2] <= -2
}

# The braces on <line>: a QML object's (Item {, Behavior on x {) is a q on
# the stack, any other (a function's, a JavaScript object's) a j.
function braces(line,   at, c) {
  for (at = 1; at <= length(line); at++) {
    c = substr(line, at, 1)
    if (c == "{")
      stack = stack (substr(line, 1, at - 1) ~ /(^|[^A-Za-z0-9_])[A-Z][A-Za-z0-9_]*(\.[A-Z][A-Za-z0-9_]*)*([ \t]+on[ \t]+[A-Za-z_.]+)?[ \t]*$/ ? "q" : "j")
    else if (c == "}" && stack != "")
      stack = substr(stack, 1, length(stack) - 1)
  }
}

function pillFile() {
  return FILENAME ~ /(^|\/)Ui\/Pill\.qml$/
}

# The file read before: a claim of the bottom with no Pill drawn.
function finish() {
  if (file != "" && claimed && !pilled)
    printf "%s:%d: pill: a pop-up at the bottom of the screen is a Pill (Ui/Pill.qml)\n", file, claimed
}

FNR == 1 {
  finish()
  file = FILENAME
  claimed = 0
  pilled = 0
  meant = 0
  call = ""
  stack = ""
}

# Style itself, the values' home, is not read.
FILENAME ~ /(^|\/)Commons\/Style\.qml$/ { next }

{
  raw = $0
  line = strip(raw)
  allowed = meant || raw ~ /\/\/[ \t]*style-values:/
  meant = raw ~ /^[ \t]*\/\/[ \t]*style-values:/
  inQml = stack == "" || substr(stack, length(stack)) == "q"
  braces(line)

  if (line ~ /(^|[^A-Za-z0-9_.])Bottom\.claim\(/ && !claimed) claimed = FNR
  if (line ~ /(^|[^A-Za-z0-9_.])Pill[ \t]*\{/) pilled = 1

  # A Border call, read whole.
  if (call == "" && match(line, /Border\.(surfaceSpec|popupSpec)\(/)) {
    call = substr(line, RSTART)
    callAt = FNR
    callAllowed = allowed
  } else if (call != "") {
    call = call " " line
  }
  if (call != "" && count(call, "\\(") <= count(call, "\\)")) {
    if (!callAllowed && (call ~ /Math\.max\(1, *Style\.space\(2\)\)/ || call ~ /,[ \t]*[1-9][0-9]*[ \t]*[,)]/))
      report(callAt, "frame", "Style.surfaceBorderWidth, or Style.normalBorderWidth for a tooltip")
    call = ""
  }

  if (allowed) next

  if (line ~ /pixelSize[ \t]*:[ \t]*[0-9]/)
    report(FNR, "type", "a size of Style.font")
  if (match(line, /letterSpacing[ \t]*:/) && unscaled(substr(line, RSTART + RLENGTH)) ~ /(^|[^A-Za-z0-9_.])(0\.[0-9]*[1-9]|[1-9][0-9]*(\.[0-9]+)?)/)
    report(FNR, "type", "Style.font.capsSpacing, or Style.space(px)")

  n = number(line, "(radius|topLeftRadius|topRightRadius|bottomLeftRadius|bottomRightRadius)")
  if (n != "" && n > 0) report(FNR, "corner", "Style.cornerRadius, or Style.smallRadius for a small thing")
  else if (line ~ /[rR]adius[ \t]*:/ && unscaled(line) ~ /Math\.(max|min)\(/ && unscaled(line) ~ /[(,][ \t]*[1-9][0-9]*(\.[0-9]+)?[ \t]*[,)]/)
    report(FNR, "corner", "Style.cornerRadius or Style.smallRadius, kept by none of its own")

  n = number(line, "(anchors\\.)?(width|height|implicitWidth|implicitHeight|spacing|rowSpacing|columnSpacing|margins|leftMargin|rightMargin|topMargin|bottomMargin|horizontalCenterOffset|verticalCenterOffset|padding|leftPadding|rightPadding|topPadding|bottomPadding|border\\.width|Layout\\.(preferred|minimum|maximum)(Width|Height))")
  if (n != "" && (n >= 2 || n <= -2)) report(FNR, "size", "Style.space(px), or the Style.spacing value for it")

  # A size made of a number: kept at least or at most one (10 or more is
  # a size of its own, a row's least height; less, a floor of a pixel or
  # two), one added or taken, one of two picked.
  value = sizeValue(line)
  if (value != "") {
    if (value ~ /Math\.(max|min)\([ \t]*[1-9][0-9]+(\.[0-9]+)?[ \t]*,/)
      report(FNR, "size", "Style.space(px) as the least or the most")
    else if (plusNumber(value))
      report(FNR, "size", "Style.space(px) added or taken, or a Style.spacing value")
    else if (twoNumbers(value))
      report(FNR, "size", "Style.space(px) for each, or a Style value for the pair")
  }
  # A bar panel's or a card's width, the class's unless it says why not.
  if (line ~ /(^|[^A-Za-z0-9_.])wantWidth[ \t]*:[ \t]*Style\.space\(/)
    report(FNR, "size", "Style.spacing.panelWidth, a panel's (the default), or why this one differs")

  n = number(line, "duration")
  if (n != "" && n != 0 && (line ~ /Animation[ \t]*\{/ || (line ~ /^[ \t]*duration[ \t]*:/ && inQml)))
    report(FNR, "motion", "a time of Style.motion")
  # A control's fade (Ui/ControlFace.qml), from rest to lit.
  n = number(line, "fade")
  if (n != "" && n > 0) report(FNR, "motion", "a time of Style.motion")

  if (!pillFile() && (line ~ /Style\.spacing\.pill(Padding|RowHeight|Gap)/ || line ~ /popups\.background,[ \t]*0\.97/))
    report(FNR, "pill", "a Pill (Ui/Pill.qml), and its sizes")
}

END { finish() }
