#!/usr/bin/env bats

# A picture another program names (a player's cover, a tray icon, a copied
# file) may be a pipe, which would hang the shell as Qt opens it, a web
# address, which would be fetched, or as big as it likes. So every Image's
# source in the shell goes through Commons/Pictures, which copies it at the
# room it is shown in ({ room } or { thumb }), or is another Image's source, or
# says in a `// picture-paths: <why>` comment above why it may be loaded as it is.

load ../test_helper

check() { # <folder>
  python3 -I - "$1" <<'PY'
import pathlib, re, sys
root = pathlib.Path(sys.argv[1])
for path in sorted(root.rglob("*.qml")):
    if "Commons" in path.relative_to(root).parts:
        continue
    lines, types, said = path.read_text().split("\n") + [""] * 9, [], False

    def rest(number, text):  # to the end of an expression that goes on
        while number < len(lines) and (text.count("(") > text.count(")") or re.match(r"\s*[?:|+&]", lines[number])):
            text, number = text + lines[number], number + 1
        return text

    for number, line in enumerate(lines, 1):
        if line.strip().startswith("//"):
            said = said or "// picture-paths: " in line
            continue
        code = re.sub(r'"(\\.|[^"\\])*"', '""', line).split("//")[0]
        where = f"{path.relative_to(root)}:{number}"
        for part in re.finditer(r"([\w.]+)?\s*(?::\s*)?\{|\}|\bsource\s*:\s*([^{}]*)", code):
            if part[0] == "}":
                types = types[:-1]
            elif part[2] is None:
                types.append(part[1] or "")
            elif types and types[-1].endswith("Image") and not said:
                if part[2].strip() != '""' and not re.search(r"Pictures\.|\.source\b", rest(number, code[part.start(2):])):
                    print(where + ": not through Pictures, nor said why")
        for call in re.finditer(r"Pictures\.(safe|waiting)\(.*", code):
            if not re.search(r"[rR]oom\b|\bthumb\b", rest(number, call[0])):
                print(where + ": asks for no room")
        if "iconPath(" in code and not said:
            print(where + ": an icon by a name not checked (Pictures.icon)")
        said = said and not code.strip()
PY
}

@test "every picture the shell loads goes through Pictures, at the room it is shown in, or says why not" {
  run check "$REPO_ROOT/src/shell"
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "the check finds a cover loaded as the player names it, one without a room, and an icon's raw name" {
  setup_scratch
  cat >"$SCRATCH/Cover.qml" <<'Q'
Item {
  Image { source: player.art }
  Image { source: Pictures.safe(player.art, "", { room: 64 }) }
  Image {
    visible: source !== ""
    source: Pictures.safe(player.art)
  }
  Image {
    // picture-paths: the shell's own
    source: logo
  }
  Loader { source: page }
  readonly property string icon: Quickshell.iconPath(name)
}
Q
  run check "$SCRATCH"
  [ "$(cut -d: -f2 <<<"$output" | tr '\n' ' ')" = "2 6 13 " ]
  teardown_scratch
}
