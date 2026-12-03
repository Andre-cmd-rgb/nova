# The places in the shell's QML that write again a size, a corner or a time
# Style gives (src/shell/Commons/Style.qml), a line each:
# "<file>:<line>: <kind>: <what to take instead>". Run over QML files:
# awk -f style-values.awk <file>...
#
#   type    a font's pixel size as a number
#   corner  a corner of some pixels as a number
#   size    a length of 2 px or more as a number: a width, a height, a
#           margin, a padding, a gap, a border; it would not grow with the
#           type and the spacing scale. The least or the most such a length
#           is kept to (Math.max(54, ...)) too, from 10 px
#   motion  an animation's time as a number, a control's fade's too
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
# is read to its closing parenthesis, over lines. POSIX awk, as the test
# may run under mawk.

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
}

# Style itself, the values' home, is not read.
FILENAME ~ /(^|\/)Commons\/Style\.qml$/ { next }

{
  raw = $0
  line = strip(raw)
  allowed = meant || raw ~ /\/\/[ \t]*style-values:/
  meant = raw ~ /^[ \t]*\/\/[ \t]*style-values:/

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

  n = number(line, "(radius|topLeftRadius|topRightRadius|bottomLeftRadius|bottomRightRadius)")
  if (n != "" && n > 0) report(FNR, "corner", "Style.cornerRadius, or Style.smallRadius for a small thing")

  n = number(line, "(anchors\\.)?(width|height|implicitWidth|implicitHeight|spacing|rowSpacing|columnSpacing|margins|leftMargin|rightMargin|topMargin|bottomMargin|horizontalCenterOffset|verticalCenterOffset|padding|leftPadding|rightPadding|topPadding|bottomPadding|border\\.width|Layout\\.(preferred|minimum|maximum)(Width|Height))")
  if (n != "" && (n >= 2 || n <= -2)) report(FNR, "size", "Style.space(px), or the Style.spacing value for it")

  # A size kept at least, or at most, a number of pixels: 10 or more is a
  # size of its own (a row's least height), less a floor of a pixel or two.
  if (line ~ /(^|[^A-Za-z0-9_])[A-Za-z_.]*([wW]idth|[hH]eight|[sS]ize|[mM]argin|[pP]adding|[sS]pacing|[rR]adius)[ \t]*:/ \
    && line ~ /Math\.(max|min)\([ \t]*[1-9][0-9]+(\.[0-9]+)?[ \t]*,/)
    report(FNR, "size", "Style.space(px) as the least or the most")

  n = number(line, "duration")
  if (n != "" && (line ~ /Animation[ \t]*\{/ || line ~ /^[ \t]*duration[ \t]*:/))
    report(FNR, "motion", "a time of Style.motion")
  # A control's fade (Ui/ControlFace.qml), from rest to lit.
  n = number(line, "fade")
  if (n != "" && n > 0) report(FNR, "motion", "a time of Style.motion")

  if (!pillFile() && (line ~ /Style\.spacing\.pill(Padding|RowHeight|Gap)/ || line ~ /popups\.background,[ \t]*0\.97/))
    report(FNR, "pill", "a Pill (Ui/Pill.qml), and its sizes")
}

END { finish() }
