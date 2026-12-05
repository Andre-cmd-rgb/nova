# A picture the shell loads without saying where it comes from, a line each:
# "<file>:<line>: <what>". Run over the shell's QML and JavaScript:
#   awk -v images="Cover ..." -f picture-paths.awk <file>...
#
# A picture another program names (an MPRIS player's cover, a tray icon, a
# file copied) may be a pipe, and Qt, opening one, blocks the shell's
# picture loading or its main thread for good; an icon's name can climb out
# of the theme to one. So every picture another program names is loaded
# through Commons/Pictures.qml, and each place that loads one says so:
#
#   - the source of an Image (any type whose name ends in Image, a Sprite,
#     an AnimatedSprite, the file's own components of one, and <images>, the
#     files whose root is one), one a PropertyChanges sets and a grouped
#     one (icon.source:) is Pictures.safe(...) and nothing else (not
#     `c ? Pictures.safe(x) : x`, nor `Pictures.safe(x) || x`, nor that on
#     the next line); one a script sets (image.source = ..., source = ...)
#     is "" or a binding of that, Qt.binding(() => Pictures.safe(...)), as
#     Pictures lets go of a picture no binding asks for, so a copy set once
#     is never made; or each says where its picture comes from in a comment
#     just above it that starts
#     `// picture-paths: <why>`: the shell's own file, a desktop entry's
#     icon, a copy Pictures or files.sh made, a picture a tool of the
#     shell's own made and checked (not a file merely in the user's
#     folders: a download may be a pipe or an SVG naming one); and so does
#     a source a Binding or a PropertyAction sets (property: "source"),
#     which the check cannot read;
#   - Quickshell.iconPath(...) is called in Commons/Pictures.qml alone
#     (Pictures.icon(), which takes a plain name), and an icon's URL is
#     built from a name ("image://icon/" + name, `image://icon/${name}`,
#     "image://icon/".concat(name)) in Commons/Pictures.js alone, or each
#     says why not in such a comment.
#
# The source is read to its end where brackets carry it over lines, and
# on where the next line goes on with an operator (|| raw, ? a : b, + x),
# past blank lines; a type's name is read where its { is on a line after
# it. A script's source is read on its own line alone, and one it adds to
# (source += x, ||=) is never safe. Text cannot see what a binding's value
# is: a property that holds Pictures.safe()'s answer, set as the source,
# needs the comment, and one that holds a name another program gave, the
# comment's word. Nor what it
# does not read as a source: a wrapper's own property handed to its Image
# (RowIcon's icon:, whose Image says where it comes from, but not each user
# of it), an alias to a source (property alias picture: image.source), a
# source a Behavior, a state's or a transition's own syntax sets, or a
# script that names the Image by another word (image["source"] = ...,
# Object.assign). Strings and comments (// and /* */, over lines too) are
# left out. POSIX awk.

function strip(line,   opens, ends, slash) {
  gsub(/\\./, "", line)
  # An icon's URL built from a name, kept as a word of its own.
  gsub(/"image:\/\/icon\/[^"]*"[ \t]*\+/, " ICONURL ", line)
  gsub(/'image:\/\/icon\/[^']*'[ \t]*\+/, " ICONURL ", line)
  gsub(/`image:\/\/icon\/[^`]*\$\{[^`]*`/, " ICONURL ", line)
  gsub(/`image:\/\/icon\/[^`]*`[ \t]*\+/, " ICONURL ", line)
  gsub(/["'`]image:\/\/icon\/[^"'`]*["'`][ \t]*\.[ \t]*concat[ \t]*\(/, " ICONURL ", line)
  gsub(/"[^"]*"/, "\"\"", line)
  gsub(/'[^']*'/, "''", line)
  # Comments, // to the end of the line and /* to */, over lines too.
  if (inblock) {
    ends = index(line, "*/")
    if (!ends) return ""
    line = " " substr(line, ends + 2)
    inblock = 0
  }
  while (1) {
    opens = index(line, "/*")
    slash = index(line, "//")
    if (slash && (!opens || slash < opens)) return substr(line, 1, slash - 1)
    if (!opens) return line
    ends = index(substr(line, opens + 2), "*/")
    if (!ends) {
      inblock = 1
      return substr(line, 1, opens - 1)
    }
    line = substr(line, 1, opens - 1) " " substr(line, opens + ends + 3)
  }
}

# Brackets opened, less those closed.
function balance(text,   n) {
  n = gsub(/[[({]/, "&", text)
  return n - gsub(/[])}]/, "&", text)
}

function image(type) {
  return type ~ /Image$/ || type ~ /^(AnimatedSprite|Sprite|PropertyChanges)$/ || isImage[type] || fileImage[type]
}

# What follows the call Pictures.safe(...) that <text> starts with; a
# newline, which no line read has, when it starts with none or the call
# does not close.
function after_safe(text,   at, c, depth) {
  if (text !~ /^Pictures\.safe[ \t]*\(/) return "\n"
  depth = 0
  for (at = index(text, "("); at <= length(text); at++) {
    c = substr(text, at, 1)
    if (c ~ /[[({]/) depth++
    else if (c ~ /[])}]/ && --depth == 0) return substr(text, at + 1)
  }
  return "\n"
}

# Whether the source set in <text> ("source: ...") is Pictures.safe(...)
# and nothing else: the call, then the end, a ; or a } with no bracket
# open.
function safe(text) {
  sub(/^[A-Za-z0-9_.]*source[ \t]*:[ \t]*/, "", text)
  return after_safe(text) ~ /^[ \t]*([;}].*)?$/
}

# Whether <text>, the value a script sets as a source, is a binding of
# Pictures.safe(...) and nothing else: Qt.binding(() => Pictures.safe(...)),
# or a function's body that returns it (() => { return ... },
# function () { return ... }), then the end, a ; or a }.
function bound(text,   end) {
  if (sub(/^Qt\.binding[ \t]*\([ \t]*(\([ \t]*\)[ \t]*=>|function[ \t]*\([ \t]*\))[ \t]*\{[ \t]*return[ \t]+/, "", text))
    end = "^[ \t]*;?[ \t]*\\}[ \t]*\\)[ \t]*([;}].*)?$"
  else if (sub(/^Qt\.binding[ \t]*\([ \t]*\([ \t]*\)[ \t]*=>[ \t]*/, "", text))
    end = "^[ \t]*\\)[ \t]*([;}].*)?$"
  else return 0
  return after_safe(text) ~ end
}

function judge() {
  if (!safe(ptext) && !pallowed)
    printf "%s:%d: the source of this %s says not where its picture comes from: one another program names goes through Pictures.safe() (Commons/Pictures.qml), and that alone, else say why it may be loaded as it is in a `// picture-paths: <why>` comment above\n", pfile, pline, ptype
  pending = 0
  pdone = 0
}

BEGIN {
  n = split(images, list, " ")
  for (i = 1; i <= n; i++) isImage[list[i]] = 1
}

FNR == 1 {
  if (pending) judge()
  depth = 0
  meant = 0
  inblock = 0
  last = ""
  split("", fileImage)
}

END { if (pending) judge() }

{
  # Said in a comment that starts with the word, on the lines just above.
  allowed = meant
  meant = $0 ~ /^[ \t]*\/\/[ \t]*picture-paths:[ \t]*[^ \t]/ || (meant && $0 ~ /^[ \t]*\/\//)
  line = strip($0)
  # A source whose brackets closed on a line before: judged once the next
  # line that is not blank does not go on with an operator.
  if (pending && pdone) {
    if (line ~ /^[ \t]*$/) next
    if (line ~ /^[ \t]*(\|\||&&|\?\?|[-?:+*\/%.,])/) pdone = 0
    else judge()
  }
  # A source carried over from the line before.
  if (pending) {
    ptext = ptext " " line
    pbalance += balance(line)
  }
  if (line ~ /Quickshell\.iconPath[ \t]*\(/ && FILENAME !~ /(^|\/)Commons\/Pictures\.qml$/ && !allowed)
    printf "%s:%d: an icon looked up by a name that may be more than a name (../../ climbs out of the theme): Pictures.icon() takes a plain name alone, else say why in a `// picture-paths: <why>` comment above\n", FILENAME, FNR
  if (line ~ / ICONURL / && FILENAME !~ /(^|\/)Commons\/Pictures\.js$/ && !allowed)
    printf "%s:%d: an icon's URL built from a name that may be more than a name (../../ climbs out of the theme): Pictures.icon() takes a plain name alone, else say why in a `// picture-paths: <why>` comment above\n", FILENAME, FNR
  # A source a script sets, an Image's (image.source = ...) or its own
  # (source = ...), not a variable declared (const source = ...): "" (none)
  # or Qt.binding(() => Pictures.safe(...)) alone, on its line; one added
  # to (source += ...) never. Set once,
  # Pictures.safe()'s answer is never asked again, and Pictures lets go of
  # a picture no binding asks for: its copy is never made.
  if (match(line, /(^|[^A-Za-z0-9_.])([A-Za-z_][A-Za-z0-9_]*\.)*source[ \t]*(\*\*|<<|>>>?|&&|\|\||\?\?|[-+*\/%&|^])?=([^=>]|$)/) && line !~ /(const|let|var)[ \t]+source[ \t]*=/ && !allowed) {
    set = substr(line, RSTART)
    sub(/^[^A-Za-z_]*/, "", set)
    sub(/^([A-Za-z_][A-Za-z0-9_]*\.)*source[ \t]*=[ \t]*/, "", set)
    if (!bound(set) && $0 !~ /source[ \t]*=[ \t]*(""|'')[ \t]*([;}]|\/[\/*]|$)/)
      printf "%s:%d: a source set from a script says not where its picture comes from: set Qt.binding(() => Pictures.safe(...)), as a copy no binding asks for is never made, or \"\", else say why in a `// picture-paths: <why>` comment above\n", FILENAME, FNR
  }
  if ($0 ~ /property[ \t]*:[ \t]*["']source["']/ && !allowed)
    printf "%s:%d: a source set by its property's name, which this check cannot read: set the picture's own source to Pictures.safe(...), else say why in a `// picture-paths: <why>` comment above\n", FILENAME, FNR
  # A grouped source (icon.source:), at the start of a line or after a { or
  # a ;.
  if (match(line, /(^|[{;])[ \t]*[A-Za-z_][A-Za-z0-9_]*\.source[ \t]*:/)) {
    if (pending) judge()
    pending = 1
    ptext = substr(line, RSTART)
    sub(/^[{;]?[ \t]*/, "", ptext)
    pbalance = balance(ptext)
    pline = FNR
    pfile = FILENAME
    ptype = "grouped source"
    pallowed = allowed
  }
  for (at = 1; at <= length(line); at++) {
    c = substr(line, at, 1)
    if (c == "{") {
      # A type's name and its { on lines of their own: the name the last
      # line that was not blank ends with.
      before = substr(line, 1, at - 1)
      if (before ~ /^[ \t]*$/) before = last
      type = ""
      if (match(before, /component[ \t]+[A-Za-z0-9_]+[ \t]*:[ \t]*[A-Z][A-Za-z0-9_.]*[ \t]*$/)) {
        decl = substr(before, RSTART, RLENGTH)
        made = decl; sub(/^component[ \t]+/, "", made); sub(/[ \t]*:.*$/, "", made)
        type = decl; sub(/^.*:[ \t]*/, "", type); sub(/[ \t]+$/, "", type)
        if (image(type)) fileImage[made] = 1
      } else if (match(before, /[A-Z][A-Za-z0-9_.]*[ \t]*$/)) {
        type = substr(before, RSTART, RLENGTH)
        sub(/[ \t]+$/, "", type)
      }
      stack[++depth] = type
    } else if (c == "}") {
      if (depth > 0) depth--
    } else if (c == "s" && depth > 0 && image(stack[depth]) && substr(line, at) ~ /^source[ \t]*:/ \
      && substr(line, 1, at - 1) ~ /(^|[{;])[ \t]*$/) {
      if (pending) judge()
      pending = 1
      ptext = substr(line, at)
      pbalance = balance(ptext)
      pline = FNR
      pfile = FILENAME
      ptype = stack[depth]
      pallowed = allowed
    }
  }
  if (pending && pbalance <= 0) pdone = 1
  if (line !~ /^[ \t]*$/) last = line
}
