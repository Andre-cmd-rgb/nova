#!/usr/bin/env python3
"""What one part of Nova names of another, and whether it is there.

  joints.py <root>    <root>: the tree as `make install` lays it out

Reads the sources, as git lists them, and prints a line for each thing that is
named and missing: its kind, a tab, where it is named, and what is missing.
Then "read", a tab and how much it looked at, which joints.bats holds to a
least amount. It runs nothing of Nova's.
"""
import glob
import json
import os
import re
import subprocess
import sys
from collections import defaultdict

ROOT = sys.argv[1]
SHELL = "src/shell/"
SETTINGS = SHELL + "plugins/settings/"


def read(file):
    try:
        with open(file, encoding="utf-8") as opened:
            return opened.read()
    except UnicodeDecodeError:
        return ""


# ---- the sources: each file's text, and its code alone

FILES = [f for f in subprocess.run(["git", "ls-files"], capture_output=True, text=True, check=True).stdout.splitlines()
         if os.path.isfile(f) and not f.endswith((".svg", ".jpg", ".png", ".lock"))]
TEXT = {f: read(f) for f in FILES}
TESTS = re.compile(r"^(tests|ci|\.github)/|/tests?/|/testing\.rs$")


def kind(file):
    end = file.rpartition(".")[2] if "." in os.path.basename(file) else ""
    if end in ("sh", "bash") or not end and re.match(r"#!.*\b(ba)?sh\b", TEXT[file]):
        return "sh"
    return end


def blank(match):
    return re.sub(r"[^\n]", " ", match[0])


def code(file):
    """The text with comments and a crate's own tests blank, all of it in its place."""
    text = TEXT[file]
    if kind(file) == "rs":
        text = re.sub(r"(?ms)^#\[cfg\(test\)\]\n(?:pub )?mod \w+ \{\n.*?^\}$", blank, text)
    mark = {"qml": "//", "js": "//", "rs": "//", "jsonc": "//", "lua": "--"}.get(kind(file), "#")
    return re.sub(rf"(?m)^[ \t]*{mark}.*$", blank, text)


CODE = {f: code(f) for f in FILES
        if f.startswith(("src/", "data/", "theme/", "install.sh")) and not TESTS.search(f)
        and not f.endswith((".md", ".html", ".mk", "Cargo.toml"))}
WORDS = defaultdict(set)  # each word of the code, and the files it is in
for f, text in CODE.items():
    for word in re.findall(r"[\w-]+", text):
        WORDS[word].add(f)

found = []


def missing(joint, file, at, what):
    """<at>: an offset in the file's text, or nothing."""
    where = f"{file}:{TEXT[file].count(chr(10), 0, at) + 1}" if at is not None else file
    found.append(f"{joint}\t{where}: {what}")


# ---- what is installed

def installed(*patterns):
    return {os.path.basename(p): p for pattern in patterns for p in glob.glob(f"{ROOT}/usr/{pattern}", recursive=True)}


PROGRAMS = {n: p for n, p in installed("lib/nova/*", "lib/nova/bin/*", "bin/nova").items() if os.path.isfile(p)}
UNITS = installed("lib/systemd/*/*")
CRATES = {name: os.path.dirname(f) + "/src/" for f in FILES if f.startswith("src/") and f.endswith("/Cargo.toml")
          for name in re.findall(r'(?m)^name = "([\w-]+)"', TEXT[f])}
# The names one program goes by, and what comes with a package of its own.
CRATES["nova-file-picker"] = CRATES["nova-share-picker"] = CRATES["nova-open-download"] = CRATES["nova-sessiond"]
CRATES["nova-battery-info"] = CRATES["nova-battery"]
DICTATION = {"nova-dictate": None, "nova-dictation": SHELL + "plugins/dictation/bin/dictation"}
SCRIPTS = {name: path for name, path in (PROGRAMS | DICTATION).items() if path and read(path).startswith("#!/bin/bash")}


def source(program):
    """What a program is made from; of a crate, where it reads its arguments."""
    if program in SCRIPTS:
        return read(SCRIPTS[program])
    return "\n".join(text for f, text in CODE.items() if f.startswith(CRATES[program])
                     and os.path.basename(f) in ("main.rs", "lib.rs", "cli.rs", "download.rs", "filechooser.rs", "share.rs", "password.rs"))


# ---- every call of one of Nova's programs: where, which, and its arguments
# (None for one that is not written out, ... for any number of them)

CALLS = []


def shell_words(text):
    words = []
    for word in re.findall(r"""(?:[^\s;|&()<>"'`$]|\$\((?:[^()]|\([^()]*\))*\)|\$\{[^}]*\}|\$|"(?:[^"\\]|\\.)*"|'[^']*')+|[;|&)<>`\n]""",
                           text.replace("\\\n", " ")):
        if word in ";|&)<>`\n":
            break
        words.append(... if re.search(r"\[@\]|\$@", word) else None if "$" in word else word.strip("'\""))
    return words


def list_words(text):
    """The items of a list as it is written, up to its end."""
    words, item, depth = [], "", 0
    for token in re.findall(r'"(?:[^"\\]|\\.)*"|.', text, re.S):
        if depth == 0 and token in ",])":
            if item.strip():
                words.append(json.loads(item) if re.fullmatch(r'\s*"(?:[^"\\]|\\["\\/nt])*"\s*', item) else None)
            item = ""
            if token != ",":
                break
            continue
        depth += {"(": 1, "[": 1, "{": 1, ")": -1, "]": -1, "}": -1}.get(token, 0)
        item += token
    return words


# Where the shell takes a word as a command, or Nova's own launchers do.
BEFORE = r"(?m)(?:^|[;|&{!`]|(?<!=)\(|\b(?:then|do|else|if|elif|while|until|exec|env|setsid|pkexec|timeout(?: -\S+(?: \d+)?)* \d+)|--|--exec)[ \t]*"
NAME = r"(?:/usr/lib/nova/(?:bin/)?)?(nova(?:-[a-z0-9]+)*)(?![\w./=-])"


def commands(file, text, offset=0):
    for m in re.finditer(BEFORE + NAME, text):
        CALLS.append((file, offset + m.start(1), m[1], shell_words(text[m.end():])))


for f, text in CODE.items():
    if kind(f) in ("qml", "js", "rs", "lua"):
        for m in re.finditer(r'(?<![\w\])])\[\s*"(nova(?:-[a-z0-9]+)+)"\s*(,|\]\.concat|)', text):
            words = list_words(text[m.end():]) if m[2] == "," else []
            CALLS += [(f, m.start(1), word, words[place + 2:]) for place, word in enumerate(words[1:])
                      if words[place] in ("--", "--exec") and re.match("nova-", word or "")]
            CALLS.append((f, m.start(1), m[1], words + ([...] if m[2] != "" and re.match(r"[^\n]*\]\.concat|\]\.concat", text[m.end(1) + 1:]) else [])))
        for m in re.finditer(r'(?:Command::new|quiet|command)\(\s*"(nova-[a-z0-9-]+)",?\s*\)((?:\s*\.args?\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\))*)', text):
            words = [word for given in re.split(r"\.args?\(&?\[?", m[2])[1:] for word in list_words(given)]
            CALLS.append((f, m.start(1), m[1], words + [...]))
        for m in re.finditer(r'(?<!event\()(?<!layer\()(?<!on_screen\()(?<!namespace = )(?<!field = )"(nova(?:-[a-z0-9]+)*(?: (?:[^"\\]|\\.)*)?)"', text) if kind(f) == "lua" else ():
            commands(f, m[1], m.start(1))
    elif kind(f) == "jsonc":
        for m in re.finditer(r'"(?:action|when|checked)": "((?:[^"\\]|\\.)*)"', text):
            commands(f, m[1].replace('\\"', " '"), m.start(1))
    elif kind(f) in ("service", "desktop"):
        for m in re.finditer(r"(?m)^(?:Try)?Exec\w*=[-@:+!]*(.*)$", text):
            commands(f, m[1], m.start(1))
    elif kind(f) == "sh":
        commands(f, text)


def spelled(words):
    """`nova <words>` as /usr/bin/nova runs it: the longest helper they spell."""
    for count in range(len(words), 0, -1):
        if all(isinstance(word, str) for word in words[:count]):
            name = "nova-" + "-".join(words[:count])
            if "/nova/bin/" in PROGRAMS.get(name, "") or name in DICTATION:
                return name, words[count:]
    return None, words


# What the docs, and what Nova itself says, tell a person to type.
for f, text in TEXT.items():
    if TESTS.search(f) or f == "NOTICE":
        continue
    for m in re.finditer(r"(?:(?<!\()`|(?m:^)|Usage: |\b[Rr]un |Try: |<code>)nova((?: +[\w<>\[\]./~\"|-]+)+)(?:\n(?: *(?://|#|--))? *([\w-]+)`)?", text):
        if f.endswith(".md") or text[m.start()] != "n":
            CALLS.append((f, m.start(), "nova", (m[1] + " " + (m[2] or "")).replace("|", " ").split()))

for at, (f, offset, name, words) in enumerate(CALLS):
    if name == "nova" and words and isinstance(words[0], str) and re.fullmatch(r"[a-z][a-z-]*", words[0]) and words[0] != "help":
        helper, rest = spelled(words)
        CALLS[at] = f, offset, helper, rest
        if not helper:
            missing("commands", f, offset, f"there is no `nova {' '.join(str(w) for w in words[:3])}`")
CALLS = [call for call in CALLS if call[2] not in (None, "nova")]

SOURCES = {}
for f, offset, name, words in CALLS:
    if name not in PROGRAMS and name not in DICTATION:
        missing("commands", f, offset, f"{name} is not installed")
        continue
    # An option, and the verb of a program that has verbs, is a word of its code.
    if name not in SOURCES:
        text = source(name)
        SOURCES[name] = re.sub(r"(?m)^[ \t]*(?:#(?! nova:args)|//).*$", "", text), "".join(re.findall(r"(?m)^# nova:args=(.*)", text))
    text, takes = SOURCES[name]
    for place, word in enumerate(words):
        if word == "--" or word is ... or "options..." in takes:
            break
        option = isinstance(word, str) and re.fullmatch(r"-[a-z]|--[a-z][a-z-]*(=.*)?", word)
        if option or place == 0 and re.fullmatch(r"[a-z][a-z-]+", word or "") and not re.match(r"\[?<|\[app", takes):
            word = word.partition("=")[0]
            around = '"' if name not in SCRIPTS else r"(?<![\w-])", '"' if name not in SCRIPTS else r"(?![\w-])"
            if not re.search(around[0] + re.escape(word) + around[1], text) and name not in ("nova-shell", "nova-settings"):
                missing("commands", f, offset, f"{name} knows no {word}")
        elif not option and "..." in takes:
            break

# ---- what the shell answers: nova-shell <target> <function> [arguments]


def block(text, at):
    """From the brace after <at> to the one that closes it."""
    depth = 0
    for m in re.compile(r'"(?:[^"\\\n]|\\.)*"|[{}]').finditer(text, at):
        depth += {"{": 1, "}": -1}.get(m[0], 0)
        if m[0] == "}" and depth == 0:
            return text[at:m.end()]
    return text[at:]


IPC, PLUGINS = defaultdict(dict), {}
for f, text in CODE.items():
    if f.endswith(".qml") and "IpcHandler" in text:
        kinds = ["IpcHandler"] + re.findall(r"component (\w+): IpcHandler", text)
        for m in re.finditer(rf"\b({'|'.join(kinds)}) \{{", text):
            body = block(text, m.start())
            for target in re.findall(r'\btarget: "([^"]*)"', body):
                for name, takes in re.findall(r"\bfunction (\w+)\(([^)]*)\)", body):
                    IPC[target][name] = len([one for one in takes.split(",") if one.strip()])
    elif f.startswith(SHELL) and f.endswith("manifest.json"):
        PLUGINS[json.loads(text)["id"]] = f

for f, offset, name, words in CALLS:
    words = words[1:] if words[:1] == ["-q"] else words
    if name != "nova-shell" or len(words) < 2 or not all(isinstance(word, str) for word in words[:2]) or words[0].startswith(("-", "<", "[")):
        continue
    target, function, given = words[0], words[1], words[2:]
    opens = target == "shell" and function in ("summon", "toggle", "hide", "call")
    if function not in IPC.get(target, {}):
        missing("shell calls", f, offset, f"the shell has no `{target} {function}`")
    elif ... not in given and len(given) != IPC[target][function] and not (opens and len(given) == 1):
        missing("shell calls", f, offset, f"`{target} {function}` takes {IPC[target][function]} arguments, not {len(given)}")
    elif opens and isinstance(given[0], str) and given[0] not in PLUGINS:
        missing("shell calls", f, offset, f"there is no plugin {given[0]}")
for f, text in CODE.items():
    if f.endswith((".qml", ".js", ".json", ".jsonc")):
        for m in re.finditer(r'(?<=")nova\.[a-z][a-z-]*(?=")', text):
            if m[0] not in PLUGINS and m[0] not in IPC:
                missing("shell calls", f, m.start(), f"there is no plugin {m[0]}")

# ---- the menu

MENU = json.loads(re.sub(r",(\s*\})", r"\1", CODE["data/defaults/menu.jsonc"]))
source_of_facts = CODE[SHELL + "plugins/menu/MenuSource.qml"] + CODE[SHELL + "plugins/menu/MenuModel.js"]
for entry, row in MENU.items():
    at = TEXT["data/defaults/menu.jsonc"].index(f'"{entry}"')
    above, inside = entry.rpartition(".")[0], any(other.startswith(entry + ".") for other in MENU)
    if above and above not in MENU:
        missing("menu", "data/defaults/menu.jsonc", at, f"{entry}: there is no {above} for it to be in")
    if "label" not in row or "icon" not in row:
        missing("menu", "data/defaults/menu.jsonc", at, f"{entry} has no label or no icon")
    if "action" not in row and not inside and f'"{entry}' not in source_of_facts:
        missing("menu", "data/defaults/menu.jsonc", at, f"{entry} does nothing and holds nothing")
    if "fact" in row and not re.search(rf"\b{row['fact']}\b", source_of_facts):
        missing("menu", "data/defaults/menu.jsonc", at, f"{entry}: nothing says whether {row['fact']} is so")
for f, text in CODE.items():
    for m in re.finditer(r'"?\bmenu\\?"?: ?\\?"([a-z][a-z.-]*)\\?"|openMenu\("([a-z.-]+)"\)', text):
        if (m[1] or m[2]) not in MENU and (m[1] or m[2]) != "root" and f != "data/defaults/menu.jsonc":
            missing("menu", f, m.start(), f"there is no menu {m[1] or m[2]}")

# ---- Settings' pages

PAGES = json.loads(TEXT[SETTINGS + "pages.json"])
ids, labels = {page["id"] for page in PAGES}, {page["label"] for page in PAGES}
settings = CODE["src/cli/bin/nova-settings"]
sections = re.search(r'(?m)^SECTIONS="(.*)"', settings)[1].split()
has = re.findall(r'"(\w+)":%s', re.search(r"(?s)read_has\(\) \{.*?\n\}", settings)[0])
for page in PAGES:
    at = TEXT[SETTINGS + "pages.json"].index(f'"id": "{page["id"]}"')
    gone = [f"{view}.qml" for view in page["views"] if f"{SETTINGS}{view}.qml" not in TEXT]
    gone += [f"the state's {one}" for one in page["sections"] if one not in sections]
    gone += [f"the state's has.{page['when'].strip('!')}"] if page.get("when", has[0]).strip("!") not in has else []
    for one in gone:
        missing("settings", SETTINGS + "pages.json", at, f"{page['id']} needs {one}")


def given(section):
    """What makes a section of the state: its function and the programs that asks, or those that write it into shell.json."""
    reads = re.search(rf"(?ms)^read_{section}\(\) \{{.*?\}}$", settings)[0]
    for name in set(re.findall(r"nova-[a-z-]+", reads)) & set(PROGRAMS):
        reads += source(name) if name in SCRIPTS else "".join(t for f, t in CODE.items() if f.startswith(CRATES[name]))
    return reads + "".join(CODE[f] for f in WORDS[section] if "of_config" in reads and kind(f) in ("sh", "json"))


# What a page shows of its section, as `info.<name>`, and what it says a change
# sets there, as `run([...], {"<name>.<name>": ...})`.
SECTION = {view: page["sections"][0] for page in PAGES for view in page["views"] if page["sections"]}
for view, section in SECTION.items():
    f = f"{SETTINGS}{view}.qml"
    text = CODE.get(f, "")
    section = (re.findall(r'property string section: "(\w+)"', text) or [section])[0]
    gives = given(section)
    for m in re.finditer(r'\binfo\.(\w+)|(?<=[{,] )"([\w.]+)": ', text):
        for name in (m[1] or m[2]).split("."):
            if not re.search(rf"\b{name}\b", gives) and (m[1] or "run(" in text[text.rfind(";", 0, m.start()):m.start()]):
                missing("settings", f, m.start(), f"`nova-settings state {section}` gives no {name}")
for f, text in TEXT.items():
    if TESTS.search(f) or f.startswith(SHELL + "plugins/calendar") or f == SHELL + "plugins/store/manifest.json":
        continue
    for m in re.finditer(r'(?:nova\.settings[^\n]{0,12}?|payload: [^\n]*)\\?"page\\?": ?\\?"([a-z-]+)\\?"|nova[- ]settings ([a-z-]+)(?= ?[`\'"\n)])', text):
        if (m[1] or m[2]) not in ids | {"state"}:
            missing("settings", f, m.start(), f"Settings has no page {m[1] or m[2]}")
    # A name may go on in the next line, after what makes that a comment.
    for m in re.finditer(r"Settings(?:\*\*)? → (?:\*\*)?(?=[A-Z])", text):
        name = re.sub(r"(?:\\n\S*)?\n[\s\"#/*-]*", " ", text[m.end():m.end() + 80])
        if not any(re.match(re.escape(label) + r"(?![\w-])", name) for label in labels):
            name = re.match(r"[\w-]+(?: & [\w-]+| [\w-]+)?", name)[0]
            missing("settings", f, m.start(), f"Settings has no page called {name}")

# ---- units, folders, layers, toggles and templates

MADE = set(re.findall(r"--unit=\"?(nova-[\w-]+)|(?m:^)unit=(nova-[\w-]+)", "\n".join(CODE.values())))
MADE = {name for pair in MADE for name in pair if name}
for f, text in TEXT.items():
    if TESTS.search(f) or not f.startswith(("src/", "data/", "theme/", "packaging/", "docs/", "install.sh", "ARCHITECTURE.md")):
        continue
    for m in re.finditer(r"(?<![\w@.-])(nova-[a-z0-9-]+)\.(service|timer|path|target|socket)(?![\w-])", text):
        if m[0] not in UNITS and m[1] not in MADE:
            missing("units", f, m.start(), f"there is no unit {m[0]}")
    for m in re.finditer(r"(/usr/(?:share|lib)/nova|\$NOVA_PATH|\$\{NOVA_PATH:-/usr/share/nova\})((?:/[\w.+-]+)+)", text):
        path = ROOT + ("/usr/share/nova" if "NOVA" in m[1] else m[1]) + m[2].rstrip(".")
        # Cut short where a name goes on with what is not written out.
        if not os.path.exists(path) and not glob.glob(glob.escape(path) + "*") and "dictat" not in path and "/wallpapers" not in path:
            missing("files", f, m.start(), f"{path[len(ROOT):]} is not installed")

LAYERS = {name for f, text in CODE.items() if f.endswith(".qml")
          for name in re.findall(r'\b(?:namespace|surfaceName|windowName|name): "(nova-[^"]+)"', text)}
TOGGLES = {os.path.basename(f)[:-4] for f in CODE if f.startswith("data/hypr/toggles/")}
TOGGLES |= set(re.findall(r"toggles/(?:hypr/)?([\w-]+)\.lua", "\n".join(CODE.values())))
for f, text in CODE.items():
    for m in re.finditer(r'(?:namespace = |field = |bind_while_layer\(|on_screen\(|IN\()((?:"\^?nova-[\w-]+[^"]*"(?:, )?)+)', text):
        for name in re.findall(r'"\^?(nova-[\w-]+)', m[1]):
            if name not in LAYERS:
                missing("layers", f, m.start(), f"the shell has no layer {name}")
for f, offset, name, words in CALLS:
    if name.startswith("nova-hyprland-toggle") and words and isinstance(words[0], str) and words[0] not in TOGGLES and words[0][0] not in "<[-":
        missing("toggles", f, offset, f"there is no toggle {words[0]}")
    if name == "nova-theme-apply":
        for app in words:
            if isinstance(app, str) and not os.path.exists(f"{ROOT}/usr/lib/nova/theme.d/{app}"):
                missing("toggles", f, offset, f"there is no {app} in theme.d")
RENDERED = {os.path.basename(f)[:-4] for f in FILES if f.startswith("theme/templates/") and f.endswith(".tpl")}
for name in sorted(RENDERED):
    if name not in {"colors.toml"} and not any(name in text for f, text in CODE.items() if not f.startswith("theme/templates/")):
        missing("unused", f"theme/templates/{name}.tpl", None, "nothing reads what it makes")

# ---- icons

ICONS = set(re.findall(r'"([\w-]+)": "\\u', CODE[SHELL + "plugins/osd/OsdModel.js"]))
for f, offset, name, words in CALLS:
    for option, icon in zip(words, words[1:]) if name == "nova-osd" else ():
        if option in ("-i", "--icon") and isinstance(icon, str) and icon not in ICONS and icon[:1] != "<":
            missing("icons", f, offset, f"the on-screen display has no icon {icon}")
for f, text in CODE.items():
    for m in re.finditer(r"(?m)^Icon=(nova.*)$", text):
        if not glob.glob(f"{ROOT}/usr/share/icons/hicolor/*/apps/{m[1]}.svg"):
            missing("icons", f, m.start(), f"{m[1]} is not installed")

# ---- the docs

for f, text in TEXT.items():
    if TESTS.search(f) or not f.endswith((".md", ".html")):
        continue
    for m in re.finditer(r'\]\(([^)\s]+)\)|(?:src|href)="([^"]+)"', text):
        link = re.sub(r"^https://github\.com/Andre-cmd-rgb/nova/blob/main/", "/", m[1] or m[2])
        path, _, anchor = link.partition("#")
        if re.match(r"[a-z]+:", link) or (f, path) == ("site/index.html", "favicon.svg"):
            continue
        path = os.path.normpath(path[1:] if path.startswith("/") else os.path.join(os.path.dirname(f), path)) if path else f
        if not os.path.exists(path):
            missing("docs", f, m.start(), f"{link} is not there")
        elif anchor:
            heads = {re.sub(r"[^\w -]", "", head.lower()).strip().replace(" ", "-") for head in re.findall(r"(?m)^#+ (.*)$", TEXT[path])}
            if anchor not in heads | set(re.findall(r'id="([^"]+)"', TEXT[path])):
                missing("docs", f, m.start(), f"{link}: no heading says so")
    for m in re.finditer(r'alt="The Nova menu in [^"]*: a search field over ([^"]*)"', text):
        if re.split(", | and ", m[1]) != [row["label"] for entry, row in MENU.items() if "." not in entry]:
            missing("docs", f, m.start(), "the words for the menu's picture are not the menu's entries")
    # A name in bold inside a sentence is a button's, or a page's.
    for m in re.finditer(r"(?<=\w |\. )\*\*([A-Z][^*+]*[^*+.?])\*\*" , text) if f.startswith("docs/") else ():
        if not any(f'"{m[1]}"' in one for one in CODE.values()):
            missing("docs", f, m.start(), f"nothing is called {m[1]}")


def chord(held, key):
    key = {"comma": ",", "arrows": "←", "escape": "Esc"}.get(key.lower(), key if len(key) > 1 else key.upper())
    return frozenset(one.strip().capitalize() for one in held.split("+") if one.strip()), key


KEYS = set()
for keys in re.findall(r"(?m)^\| (.+?) \| .* \|$", TEXT["docs/keys.md"].split("<!-- keys -->")[1]):
    for one in re.split(r", (?=\S)", keys):
        held, key = re.match(r"((?:(?:Super|Shift|Ctrl|Alt)\+)*)(.*)", one).groups()
        each = "1234567890" if "…" in key else key.split(" ") if "←" in key else [key]
        KEYS |= {chord(held, single) for single in each}
for f, text in TEXT.items():
    if f.startswith(("docs/", "site/", "README")) and f.endswith((".md", ".html")):
        text = text.split("<!-- keys -->")[0]
        for m in re.finditer(r"((?:(?:Super|Ctrl|Alt|Shift)\+)+)(\w+|[,/])|<kbd>(Super)</kbd> ?<kbd>(\w+)</kbd>", text):
            if "Super" in m[0] and chord(m[1] or m[3], m[2] or m[4]) not in KEYS:
                missing("docs", f, m.start(), f"no key is {m[0]}")

# ---- what nothing names

# A name in a comment or a README that no code has is of something gone.
THERE = set(PROGRAMS) | set(WORDS) | set(CRATES) | {"nova-ci"} | {re.match(r"[\w-]*", part)[0] for f in [*FILES, *UNITS] for part in f.split("/")}
for f, text in TEXT.items():
    if TESTS.search(f) or not f.startswith(("src/", "data/", "theme/", "packaging/", "docs/", "ARCHITECTURE.md", "install.sh", "NOTICE")):
        continue
    for m in re.finditer(r"(?<![\w./@-])nova-[a-z]+(?:-[a-z]+)*(?![\w-])", text):
        said = text[text.rfind("\n", 0, m.start()) + 1:m.start()]
        if (f not in CODE or re.search(r"//|#|--", said)) and m[0] not in THERE and f != "src/cli/nova":  # its own example
            missing("gone", f, m.start(), f"there is no {m[0]}")

# A variable a test sets for what it runs, and nothing reads any more: the test
# then acts on the computer it runs on.
SEAMS = defaultdict(list)
for f, text in TEXT.items():
    for m in re.finditer(r"\bNOVA_[A-Z0-9_]+", text) if f != "tests/unit/tools/joints.bats" else ():
        if not re.match(r"[ \t]*(#|//)", text[text.rfind("\n", 0, m.start()) + 1:m.start()]):
            SEAMS[m[0]].append((f, m.start()))
for name, places in SEAMS.items():
    if len(places) == 1 and places[0][0].startswith("tests/") and "silent-checks" not in places[0][0]:
        missing("unused", *places[0], f"nothing reads {name}")

CALLED = defaultdict(set)
for f, offset, name, words in CALLS:
    CALLED[name].add(f)
for name, path in sorted(PROGRAMS.items()):
    offered = name in SCRIPTS and "# nova:summary=" in source(name) and "# nova:hidden=true" not in source(name)
    if not offered and not {f for f in WORDS[name.split(".")[0]] | CALLED[name] if os.path.basename(f) != name}:
        missing("unused", name, None, "nothing calls it, and no help offers it")
# Dictation's own page comes with its package; qmldir and the manifests name files too.
SHELL_WORDS = defaultdict(set)
for f, text in CODE.items():
    if f.startswith(SHELL) or kind(f) == "sh":
        for word in re.findall(r"\w+(?:-\w+)*", text):
            SHELL_WORDS[word].add(f)
for f in CODE:
    if f.startswith(SHELL) and f.endswith((".qml", ".js", ".sh")):
        if not SHELL_WORDS[os.path.basename(f).rpartition(".")[0]] - {f}:
            missing("unused", f, None, "nothing uses it")

print("\n".join(sorted(set(found))))
print(f"read\t{len(CALLS)} calls, {len(IPC)} targets, {len(PLUGINS)} plugins, {len(KEYS)} keys, {len(PROGRAMS)} programs, {len(MENU)} menu entries")
