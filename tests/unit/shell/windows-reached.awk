# The QML files that make a window and are reached from the parts loaded
# all the time, a line each. Run from the shell's folder over all of its
# QML files: awk -v roots="<file> ..." -f windows-reached.awk <file>...
#
# A file is reached from a root by the types it is made of, found as QML
# finds them: <Alias>.<T> in the folder imported as <Alias>; <T> in a folder
# imported without one (import "dir", import qs.Ui), the last first, then
# in the file's own folder; any other is Qt's or Quickshell's. A window is
# one of Quickshell's (PanelWindow, FloatingWindow, PopupWindow,
# WlSessionLock), or a file whose top object is one, as Ui/PanelSurface.qml
# is. A file counts when it makes one inside it, or is a root that is one;
# a file that is a window counts where it is used.
#
# A window made only once it is wanted does not count, nor do the files it
# alone reaches: one inside a LazyLoader (or Ui/CardLoader.qml, which is
# one) or a Component, or a bar panel's card, given to Ui/Panel.qml as its
# `surface:`, which makes it as the panel opens. One made at login all the
# same counts: in a LazyLoader set `active: true` or `loading: true`, in a
# CardLoader set `wanted: true` or `kept:` (anything but false), or the card
# of a Panel set `kept:` (anything but false) in its own file.
#
# What it cannot see: a file made from its address (a Loader's source or
# setSource, Qt.createComponent), and whether a window inside a Loader is
# made at login or later; the list says which.
# POSIX awk, as the test may run under mawk.
function strip(line) {
  gsub(/\\./, "", line)
  gsub(/"[^"]*"/, "\"\"", line)
  gsub(/'[^']*'/, "''", line)
  sub(/\/\/.*/, "", line)
  return line
}

# <path> with ./ and dir/.. taken out.
function norm(path,   parts, count, i, out, kept, k) {
  count = split(path, parts, "/")
  k = 0
  for (i = 1; i <= count; i++) {
    if (parts[i] == "" || parts[i] == ".") continue
    if (parts[i] == ".." && k > 0 && kept[k] != "..") { k--; continue }
    kept[++k] = parts[i]
  }
  out = ""
  for (i = 1; i <= k; i++) out = out (i > 1 ? "/" : "") kept[i]
  return out
}

function folder(path) {
  if (path !~ /\//) return ""
  sub(/\/[^\/]*$/, "", path)
  return path
}

function under(dir, name) {
  return dir == "" ? name : dir "/" name
}

# The file that type <type> (<T> or <Alias>.<T>) used in <file> is, or "".
function resolve(file, type,   alias, candidate, i) {
  alias = ""
  if (index(type, ".")) {
    alias = type
    sub(/\..*/, "", alias)
    sub(/^[^.]*\./, "", type)
  }
  for (i = imports[file]; i >= 1; i--) {
    if (importedAs[file, i] != alias) continue
    candidate = under(imported[file, i], type ".qml")
    if (candidate in known) return candidate
  }
  if (alias != "") return ""
  candidate = under(folder(file), type ".qml")
  return (candidate in known) ? candidate : ""
}

function isWindow(file, type,   target, bare) {
  bare = type
  sub(/^.*\./, "", bare)
  if (bare in builtin) return 1
  target = resolve(file, type)
  return target != "" && (target in windowFile)
}

FNR == 1 {
  file = norm(FILENAME)
  known[file] = 1
  imports[file] = 0
  uses[file] = 0
  top[file] = ""
  depth = 0
}

# The folders it imports: one of its own (import "dir") or the shell's
# (import qs.Ui), each with its alias, or "".
/^[ \t]*import[ \t]+("[^"]+"|qs\.)/ {
  target = $0
  sub(/^[ \t]*import[ \t]+/, "", target)
  as = ""
  if (match(target, /[ \t]as[ \t]+[A-Za-z_][A-Za-z0-9_]*/)) {
    as = substr(target, RSTART, RLENGTH)
    sub(/^[ \t]as[ \t]+/, "", as)
  }
  sub(/[ \t].*/, "", target)
  if (target ~ /^qs\./) {
    target = substr(target, 4)
    gsub(/\./, "/", target)
  } else {
    gsub(/"/, "", target)
    if (target ~ /\.js$/) next
    target = under(folder(file), target)
  }
  imported[file, ++imports[file]] = norm(target)
  importedAs[file, imports[file]] = as
  next
}

# The objects it is made of, the first its top one, each in the block its
# brace opens: the braces are followed, and a block opened by a LazyLoader,
# a CardLoader, a Component or `surface:` is made later, with all inside it,
# unless what is set in it makes it at login (seen at the end, once the
# file's top type is known).
function sets(text, id,   kind) {
  kind = blockType[id]
  if (kind == "LazyLoader" && text ~ /(^|[^A-Za-z0-9_.])(active|loading)[ \t]*:[ \t]*true[ \t]*(;|$)/) blockMade[id] = 1
  if (kind == "CardLoader" && (text ~ /(^|[^A-Za-z0-9_.])wanted[ \t]*:[ \t]*true[ \t]*(;|$)/ || keeps(text))) blockMade[id] = 1
  if (id == fileBlock[file] && keeps(text)) fileKept[file] = 1
}

function keeps(text) {
  return text ~ /(^|[^A-Za-z0-9_.])kept[ \t]*:/ && text !~ /(^|[^A-Za-z0-9_.])kept[ \t]*:[ \t]*false[ \t]*(;|$)/
}

{
  line = strip($0)
  while (match(line, /[{}]/)) {
    head = substr(line, 1, RSTART - 1)
    brace = substr(line, RSTART, 1)
    line = substr(line, RSTART + 1)
    if (depth > 0) sets(head, block[depth])
    if (brace == "}") {
      if (depth > 0) depth--
      continue
    }
    type = ""
    if (match(head, /(^|[^A-Za-z0-9_.])([A-Za-z_][A-Za-z0-9_]*\.)?[A-Z][A-Za-z0-9_]*[ \t]*$/)) {
      type = substr(head, RSTART, RLENGTH)
      sub(/[ \t]*$/, "", type)
      sub(/^[^A-Za-z_]/, "", type)
    }
    depth++
    block[depth] = ++blocks
    blockUp[blocks] = depth > 1 ? block[depth - 1] : 0
    blockType[blocks] = type
    blockFile[blocks] = file
    blockSurface[blocks] = head ~ /(^|[^A-Za-z0-9_])surface[ \t]*:[ \t]*([A-Za-z_][A-Za-z0-9_]*\.)?[A-Z][A-Za-z0-9_]*[ \t]*$/
    if (depth == 1) fileBlock[file] = blocks
    if (type == "") continue
    if (top[file] == "") top[file] = type
    else {
      used[file, ++uses[file]] = type
      usedIn[file, uses[file]] = blocks
    }
  }
  if (depth > 0) sets(line, block[depth])
}

# Whether block <id> is made only once wanted: it or a block round it.
function later(id,   kind) {
  for (; id; id = blockUp[id]) {
    kind = blockType[id]
    if ((kind == "LazyLoader" || kind == "CardLoader") && !blockMade[id]) return 1
    if (kind == "Component") return 1
    if (blockSurface[id] && !fileKept[blockFile[id]] && resolve(blockFile[id], top[blockFile[id]]) == "Ui/Panel.qml") return 1
  }
  return 0
}

END {
  builtin["PanelWindow"] = builtin["FloatingWindow"] = builtin["PopupWindow"] = builtin["WlSessionLock"] = 1
  # Files whose top object is a window, until no more are found.
  do {
    more = 0
    for (file in known)
      if (!(file in windowFile) && top[file] != "" && isWindow(file, top[file])) { windowFile[file] = 1; more = 1 }
  } while (more)

  count = split(roots, queue, " ")
  for (i = 1; i <= count; i++) { queue[i] = norm(queue[i]); isRoot[queue[i]] = 1; seen[queue[i]] = 1 }
  for (head = 1; head <= count; head++) {
    file = queue[head]
    if (!(file in known)) continue
    reported = isRoot[file] && (file in windowFile)
    if (top[file] != "") {
      target = resolve(file, top[file])
      if (target != "" && !(target in seen)) { seen[target] = 1; queue[++count] = target }
    }
    for (k = 1; k <= uses[file]; k++) {
      if (later(usedIn[file, k])) continue
      if (!(file in windowFile) && isWindow(file, used[file, k])) reported = 1
      target = resolve(file, used[file, k])
      if (target != "" && !(target in seen)) { seen[target] = 1; queue[++count] = target }
    }
    if (reported) print file
  }
}
