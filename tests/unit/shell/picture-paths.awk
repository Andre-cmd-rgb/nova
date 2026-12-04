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
#   - the source of an Image (any type whose name ends in Image, the file's
#     own components of one, and <images>, the files whose root is one) is
#     Pictures.safe(...), or says where its picture comes from in a comment
#     just above it that starts `// picture-paths: <why>`: the shell's own
#     file, the user's, a copy Pictures or files.sh made;
#   - Quickshell.iconPath(...) is called in Commons/Pictures.qml alone
#     (Pictures.icon(), which takes a plain name), and an icon's URL is
#     built from a name ("image://icon/" + name, `image://icon/${name}`) in
#     Commons/Pictures.js alone, or each says why not in such a comment.
#
# The source is read to its end where brackets carry it over lines. Text
# cannot see what a binding's value is: a property that holds
# Pictures.safe()'s answer, set as the source, needs the comment, and one
# that holds a name another program gave, the comment's word. Nor a source
# set from a script (`image.source = ...`), nor an expression carried to the
# next line by an operator with no bracket open. Strings and comments are
# left out. POSIX awk.

function strip(line) {
  gsub(/\\./, "", line)
  # An icon's URL built from a name, kept as a word of its own.
  gsub(/"image:\/\/icon\/[^"]*"[ \t]*\+/, " ICONURL ", line)
  gsub(/'image:\/\/icon\/[^']*'[ \t]*\+/, " ICONURL ", line)
  gsub(/`image:\/\/icon\/[^`]*\$\{[^`]*`/, " ICONURL ", line)
  gsub(/"[^"]*"/, "\"\"", line)
  gsub(/'[^']*'/, "''", line)
  sub(/\/\/.*/, "", line)
  return line
}

# Brackets opened, less those closed.
function balance(text,   n) {
  n = gsub(/[[({]/, "&", text)
  return n - gsub(/[])}]/, "&", text)
}

function image(type) {
  return type ~ /Image$/ || isImage[type] || fileImage[type]
}

function judge() {
  if (ptext !~ /Pictures\.safe[ \t]*\(/ && !pallowed)
    printf "%s:%d: the source of this %s says not where its picture comes from: one another program names goes through Pictures.safe() (Commons/Pictures.qml), else say why it may be loaded as it is in a `// picture-paths: <why>` comment above\n", FILENAME, pline, ptype
  pending = 0
}

BEGIN {
  n = split(images, list, " ")
  for (i = 1; i <= n; i++) isImage[list[i]] = 1
}

FNR == 1 {
  if (pending) judge()
  depth = 0
  meant = 0
  split("", fileImage)
}

END { if (pending) judge() }

{
  # Said in a comment that starts with the word, on the lines just above.
  allowed = meant
  meant = $0 ~ /^[ \t]*\/\/[ \t]*picture-paths:[ \t]*[^ \t]/ || (meant && $0 ~ /^[ \t]*\/\//)
  line = strip($0)
  # A source carried over from the line before.
  if (pending) {
    ptext = ptext " " line
    pbalance += balance(line)
  }
  if (line ~ /Quickshell\.iconPath[ \t]*\(/ && FILENAME !~ /(^|\/)Commons\/Pictures\.qml$/ && !allowed)
    printf "%s:%d: an icon looked up by a name that may be more than a name (../../ climbs out of the theme): Pictures.icon() takes a plain name alone, else say why in a `// picture-paths: <why>` comment above\n", FILENAME, FNR
  if (line ~ / ICONURL / && FILENAME !~ /(^|\/)Commons\/Pictures\.js$/ && !allowed)
    printf "%s:%d: an icon's URL built from a name that may be more than a name (../../ climbs out of the theme): Pictures.icon() takes a plain name alone, else say why in a `// picture-paths: <why>` comment above\n", FILENAME, FNR
  for (at = 1; at <= length(line); at++) {
    c = substr(line, at, 1)
    if (c == "{") {
      before = substr(line, 1, at - 1)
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
      ptype = stack[depth]
      pallowed = allowed
    }
  }
  if (pending && pbalance <= 0) judge()
}
