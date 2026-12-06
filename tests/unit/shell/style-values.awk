# The places in the shell's QML that write again a size, a corner or a time
# Style gives (src/shell/Commons/Style.qml), a line each:
# "<file>:<line>: <kind>: <what to take instead>". Run over QML files:
# awk -f style-values.awk <file>...
#
#   type    a font's pixel size or letter spacing that holds a number of
#           its own: alone, added or taken, picked (big ? 20 : 14), or kept
#           at least or at most one from 2 px
#   corner  a corner (radius, a corner property) that holds a number of its
#           own, scaled or not, in any of those ways: it would be round in a
#           square theme (Math.max(Style.space(4), Style.cornerRadius))
#   size    a length (a property whose name ends in Width, Height, Size,
#           Margin, Padding, Spacing, Offset, Gap, Pad or Inset: gap, _pad,
#           ringGap, verticalInset; not a count, pageSize) or a place (x, y,
#           or a name that ends in X or Y: cornerX, arrowX; not a speed or
#           a count along an axis, velocityY, tileCountX) of 2 px or more as a
#           number; it would not grow with the type and the spacing scale.
#           Also one
#           that adds or takes such a number, before or after
#           (words.implicitWidth + 20, 20 + x), picks one (current ? 2 : 1,
#           wide ? Style.space(300) : 200), or is kept at least or at most
#           one, from 10 px, first or not (Math.max(54, ...), Math.min(x,
#           400)); and a bar panel's width of its own (any wantWidth but
#           Style.spacing.panelWidth). Numbers inside Style.space(),
#           Style.spaceReal() and Style.barSize() are scaled, and a number
#           that multiplies is a count or a share (24 * hourHeight,
#           height * 16 / 9, 2 * gap), both left alone; so are an image's
#           sourceSize, a lineHeight, and a BarButton's margin, which it
#           scales itself
#   motion  an animation's time, or a duration property declared, alone,
#           added to or picked (slow ? 400 : 200), a control's fade's too; a
#           time of nought, a pause's, a wait declared (holdDuration), a
#           time worked out from a speed and kept at least a floor, or a key
#           of a JavaScript object is no animation's
#   frame   a floating card's frame (Border.surfaceSpec, popupSpec) of a
#           width of its own
#   pill    the pill's sizes or its face (pill-padding, pill-row-height,
#           pill-gap, the popups' background at 0.97) outside Ui/Pill.qml,
#           a pop-up at the bottom of the screen (Bottom.claim) in a file
#           that draws no PillWindow, or a Pill outside Ui/PillWindow.qml:
#           the OSD's volume card was once twice the dictation's pill, each
#           sized by itself, and the dictation's pill, in a window of its
#           own, a pixel taller than the volume's at a scale of 1.6
#
# Commons/Style.qml, where the values are, is not read. A line with
# `// style-values: <why>` at its end, or under a comment line
# that says it, is meant. Strings and comments, // and /* */, are left out.
# A line is read a property at a time, cut at ;, { and }, each in the place
# it is in: a QML object's (with its type), a grouped property's (font {
# letterSpacing: ... }), or JavaScript's (a function's body, an object
# literal), where nothing is read. A Border call is read to its closing
# parenthesis, over lines. POSIX awk, as the test may run under mawk.

# <line> without its strings and comments; a /* */ comment is followed over
# lines (<incomment>).
function strip(line,   out, a, b) {
  gsub(/\\./, "", line)
  gsub(/"[^"]*"/, "\"\"", line)
  gsub(/'[^']*'/, "''", line)
  out = ""
  while (line != "") {
    if (incomment) {
      b = index(line, "*/")
      if (!b) return out
      line = substr(line, b + 2)
      incomment = 0
      continue
    }
    a = index(line, "/*")
    b = index(line, "//")
    if (b && (!a || b < a)) return out substr(line, 1, b - 1)
    if (!a) return out line
    out = out substr(line, 1, a - 1) " "
    line = substr(line, a + 2)
    incomment = 1
  }
  return out
}

function count(text, what,   copy) {
  copy = text
  return gsub(what, "", copy)
}

function abs(n) {
  return n < 0 ? -n : n
}

# A finding, once a kind a line.
function report(at, kind, what) {
  if ((at SUBSEP kind) in told) return
  told[at, kind] = 1
  printf "%s:%d: %s: %s\n", FILENAME, at, kind, what
}

# <value> with each Style.space(...), Style.spaceReal(...) and
# Style.barSize(...) as <as> (S when none is given): the numbers in them are
# scaled.
function unscaled(value, as,   out, at, depth, c) {
  if (as == "") as = "S"
  out = ""
  while (match(value, /Style\.(space|spaceReal|barSize)\(/)) {
    out = out substr(value, 1, RSTART - 1) as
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

# Whether <value> is a number alone, of <least> or more by its size.
function alone(value, least) {
  return value ~ /^[ \t]*-?[0-9]+(\.[0-9]+)?[ \t]*$/ && abs(value + 0) >= least
}

# Whether <value> keeps a number of <least> or more as its least or its
# most: an argument of Math.max or Math.min, first or not.
function bound(value, least,   rest, at, depth, c, arg) {
  rest = value
  while (match(rest, /Math\.(max|min)\(/)) {
    rest = substr(rest, RSTART + RLENGTH)
    depth = 1
    arg = ""
    for (at = 1; at <= length(rest) && depth > 0; at++) {
      c = substr(rest, at, 1)
      if (c == "(" || c == "[") depth++
      else if (c == ")" || c == "]") depth--
      if (depth == 0 || (depth == 1 && c == ",")) {
        if (alone(arg, least)) return 1
        arg = ""
      } else {
        arg = arg c
      }
    }
  }
  return 0
}

# Whether <value> adds or takes a number of <least> or more, after
# (x + 20, w - 2) or before (20 + x), not one that multiplies (2 * gap) or
# a minus sign (-2).
function plus(value, least,   rest, n) {
  rest = value
  while (match(rest, /[A-Za-z0-9_)\]][ \t]*[-+][ \t]*[0-9]+(\.[0-9]+)?/)) {
    n = substr(rest, RSTART, RLENGTH)
    rest = substr(rest, RSTART + RLENGTH)
    if (rest ~ /^[ \t]*[*\/.]/) continue
    sub(/^.*[-+][ \t]*/, "", n)
    if (n + 0 >= least) return 1
  }
  rest = value
  while (match(rest, /(^|[(,?:])[ \t]*[0-9]+(\.[0-9]+)?[ \t]*[-+][ \t]*[^-+ \t0-9]/)) {
    n = substr(rest, RSTART, RLENGTH)
    rest = substr(rest, RSTART + RLENGTH - 1)
    sub(/^[(,?:]?[ \t]*/, "", n)
    if (n + 0 >= least) return 1
  }
  return 0
}

# Whether <value> picks a number of <least> or more by its size, as either
# branch (on ? 2 : 1, wide ? Style.space(300) : 200); not a factor picked
# (Style.space(10) * (wide ? 2 : 1)).
function pick(value, least,   rest, n) {
  if (!index(value, "?")) return 0
  if (value ~ /[*\/][ \t]*\([^()]*\?[^()]*\)/ || value ~ /\([^()]*\?[^()]*\)[ \t]*[*\/]/) return 0
  rest = value
  while (match(rest, /\?[ \t]*-?[0-9]+(\.[0-9]+)?[ \t]*:/)) {
    n = substr(rest, RSTART + 1, RLENGTH - 2)
    rest = substr(rest, RSTART + RLENGTH)
    if (abs(n + 0) >= least) return 1
  }
  rest = substr(value, index(value, "?"))
  while (match(rest, /:[ \t]*-?[0-9]+(\.[0-9]+)?[ \t]*($|[),\]])/)) {
    n = substr(rest, RSTART + 1)
    rest = substr(rest, RSTART + RLENGTH)
    if (abs(n + 0) >= least) return 1
  }
  return 0
}

# How <value> holds a number of its own: alone, as a bound of
# <boundLeast> or more (none checked for a <boundLeast> of 0), added or
# taken, or picked; "" for none. A number that multiplies is a count or a
# share (24 * hourHeight, height * 16 / 9), and left alone.
function own(value, least, boundLeast) {
  if (alone(value, least)) return "alone"
  if (boundLeast > 0 && bound(value, boundLeast)) return "bound"
  if (plus(value, least)) return "plus"
  if (pick(value, least)) return "pick"
  return ""
}

# Whether the property <leaf> is a length: a width, a height, a size, a
# margin, a padding, a spacing, an offset, a gap, a pad or an inset (gap,
# _pad, padX, ringGap, verticalInset), not a touchpad.
function length_(leaf) {
  return leaf ~ /([wW]idth|[hH]eight|[sS]ize|[mM]argins?|[pP]adding|[sS]pacing|Offset)$/ \
    || leaf ~ /^_?(gap|pad|inset)([XY]|Left|Right|Top|Bottom)?$/ \
    || leaf ~ /[a-z0-9](Gap|Pad|Inset)([XY]|Left|Right|Top|Bottom)?$/
}

# Whether the property <leaf> is a place: x, y, or one named for one
# (cornerX, _shiftY, arrowX); not a speed, a scale or a count along an
# axis (velocityY, scaleX, tileCountX), its word whole: at the start of the
# name or after a lower-case letter, as camelCase has it.
function place(leaf) {
  if (leaf ~ /^_?(velocity|speed|scale|ratio|factor|count|index|steps?)[XY]$/ \
    || leaf ~ /[a-z0-9](Velocity|Speed|Scale|Ratio|Factor|Count|Index|Steps?)[XY]$/) return 0
  return leaf ~ /^[xy]$/ || leaf ~ /[a-z0-9][XY]$/
}

# Whether the property <leaf> is a count named a size: so many to a page, a
# batch or a cache.
function counted(leaf) {
  return leaf ~ /^_?(page|batch|chunk|buffer|cache|pool|queue|history|sample)Size$/
}

# Whether the duration <name> is a wait, not a motion: how long a press is
# held, or a thing stays.
function waiting(name) {
  return name ~ /([hH]old|[wW]ait|[lL]inger|[iI]dle|[dD]well|[sS]tay|[dD]elay)Duration$/
}

# The braces' stack: a QML object's (Item {, Behavior on x {) is a q, with
# its type in <types>; a grouped property's (font {) a g, with its name; any
# other (a function's, a JavaScript object's) a j.
function push(before,   word) {
  if (match(before, /(^|[^A-Za-z0-9_.])[A-Z][A-Za-z0-9_]*(\.[A-Z][A-Za-z0-9_]*)*([ \t]+on[ \t]+[A-Za-z_.]+)?[ \t]*$/)) {
    word = substr(before, RSTART, RLENGTH)
    sub(/^[^A-Z]*/, "", word)
    sub(/[ \t].*$/, "", word)
    stack = stack "q"
    types[length(stack)] = word
  } else if (before ~ /^[ \t]*[a-z][A-Za-z0-9_]*[ \t]*$/ && before !~ /^[ \t]*(else|try|do|finally|return)[ \t]*$/) {
    word = before
    gsub(/[ \t]/, "", word)
    stack = stack "g"
    types[length(stack)] = word
  } else {
    stack = stack "j"
  }
}

function pop() {
  if (stack != "") stack = substr(stack, 1, length(stack) - 1)
}

# The QML type the stack is in, past grouped properties; "" at the top.
function objectType(   at) {
  for (at = length(stack); at > 0; at--)
    if (substr(stack, at, 1) == "q") return types[at]
  return ""
}

# The line's pieces, cut at ;, { and }, each judged in the place it is in,
# and the stack carried on.
function walk(line,   at, c, start) {
  start = 1
  for (at = 1; at <= length(line); at++) {
    c = substr(line, at, 1)
    if (c != "{" && c != "}" && c != ";") continue
    judge(substr(line, start, at - start))
    if (c == "{") push(substr(line, start, at - start))
    else if (c == "}") pop()
    start = at + 1
  }
  judge(substr(line, start))
}

# A property set or declared in <text>, judged: in a QML object or a
# grouped property only, not in JavaScript.
function judge(text,   top, head, name, leaf, value, declared, how) {
  if (allowed) return
  top = substr(stack, length(stack))
  if (top == "j") return
  if (!match(text, /^[ \t]*((readonly|required|default)[ \t]+)*(property[ \t]+[A-Za-z_.<>]+[ \t]+)?[A-Za-z_][A-Za-z0-9_.]*[ \t]*:/)) return
  head = substr(text, 1, RLENGTH)
  value = substr(text, RLENGTH + 1)
  declared = head ~ /(^|[ \t])property[ \t]/
  name = head
  sub(/[ \t]*:$/, "", name)
  sub(/^.*[ \t]/, "", name)
  if (top == "g") name = types[length(stack)] "." name

  if (name ~ /(^|\.)pixelSize$/) {
    if (own(unscaled(value), 0.001, 2) != "") report(FNR, "type", "a size of Style.font")
    return
  }
  if (name ~ /(^|\.)letterSpacing$/) {
    if (own(unscaled(value), 0.001, 2) != "") report(FNR, "type", "Style.font.capsSpacing, or Style.space(px)")
    return
  }
  # A corner: a scaled number is one of its own too, and round in a
  # square theme.
  if (name ~ /([rR]adius|^corner|Corner)$/) {
    how = own(unscaled(value, "1"), 0.001, 0.001)
    if (how == "alone") report(FNR, "corner", "Style.cornerRadius, or Style.smallRadius for a small thing")
    else if (how != "") report(FNR, "corner", "Style.cornerRadius or Style.smallRadius, kept by none of its own")
    return
  }
  # A bar panel's or a card's width, the class's unless it says why not.
  if (name == "wantWidth") {
    if (value !~ /^[ \t]*Style\.spacing\.panelWidth[ \t]*$/)
      report(FNR, "size", "Style.spacing.panelWidth, a panel's (the default), or why this one differs")
    return
  }
  # A length or a place; not an image's decoding size, a line's height (a
  # factor), a count named a size (pageSize), or a bar button's margin,
  # which it scales itself (Style.spaceReal(margin)).
  leaf = name
  sub(/^.*\./, "", leaf)
  if ((length_(leaf) || place(leaf)) && leaf !~ /^(lineHeight|wordSpacing)$/ && name !~ /(^|\.)sourceSize(\.|$)/ && !counted(leaf)) {
    if (name == "margin" && (objectType() == "BarButton" || FILENAME ~ /(^|\/)Ui\/BarButton\.qml$/)) return
    how = own(unscaled(value), 2, 10)
    if (how == "alone") report(FNR, "size", "Style.space(px), or the Style.spacing value for it")
    else if (how == "bound") report(FNR, "size", "Style.space(px) as the least or the most")
    else if (how == "plus") report(FNR, "size", "Style.space(px) added or taken, or a Style.spacing value")
    else if (how == "pick") report(FNR, "size", "Style.space(px) for each, or a Style value for the pair")
    return
  }
  # An animation's time, alone, added to or picked; one worked out from a
  # speed, kept at least a floor, is left alone (a tray menu's glide, the
  # media title's scroll). A pause's is a wait, not a motion. A control's
  # fade (Ui/ControlFace.qml), from rest to lit.
  if ((name == "duration" && !declared && objectType() !~ /^PauseAnimation$/) || (declared && name ~ /[dD]uration$/ && !waiting(name)) || name == "fade") {
    if (own(unscaled(value), 0.001, 0) != "") report(FNR, "motion", "a time of Style.motion")
  }
}

function pillFile() {
  return FILENAME ~ /(^|\/)Ui\/Pill\.qml$/
}

function pillWindowFile() {
  return FILENAME ~ /(^|\/)Ui\/PillWindow\.qml$/
}

# The file read before: a claim of the bottom with no PillWindow drawn.
function finish() {
  if (file != "" && claimed && !pilled)
    printf "%s:%d: pill: a pop-up at the bottom of the screen is a Pill in a PillWindow (Ui/PillWindow.qml)\n", file, claimed
}

FNR == 1 {
  finish()
  file = FILENAME
  claimed = 0
  pilled = 0
  meant = 0
  call = ""
  stack = ""
  incomment = 0
}

# Style itself, the values' home, is not read.
FILENAME ~ /(^|\/)Commons\/Style\.qml$/ { next }

{
  raw = $0
  line = strip(raw)
  split("", told)
  allowed = meant || raw ~ /\/\/[ \t]*style-values:/
  meant = raw ~ /^[ \t]*\/\/[ \t]*style-values:/

  # Each by its name alone or under its module's (Ui.Pill, Commons.Bottom).
  if (line ~ /(^|[^A-Za-z0-9_.])([A-Za-z_][A-Za-z0-9_]*\.)?Bottom\.claim\(/ && !claimed) claimed = FNR
  if (line ~ /(^|[^A-Za-z0-9_.])([A-Za-z_][A-Za-z0-9_]*\.)?PillWindow[ \t]*\{/) pilled = 1
  if (!pillWindowFile() && line ~ /(^|[^A-Za-z0-9_.])([A-Za-z_][A-Za-z0-9_]*\.)?Pill[ \t]*\{/)
    report(FNR, "pill", "a Pill shows in a PillWindow (Ui/PillWindow.qml), which places every pill alike")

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

  walk(line)

  if (!allowed && !pillFile() && (line ~ /Style\.spacing\.pill(Padding|RowHeight|Gap)/ || line ~ /popups\.background,[ \t]*0\.97/))
    report(FNR, "pill", "a Pill (Ui/Pill.qml), and its sizes")
}

END { finish() }
