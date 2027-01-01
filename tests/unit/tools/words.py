"""words.py [file...]: what in Nova's texts is not written as ARCHITECTURE.md's
"The words" has it, a line each: file:line: what, and the text. Exits 1 if
there was any. With no files, all that hold texts a person reads.

It reads the texts by their quotes, so a word only in code can look like one:
a name that keeps its capitals goes in NAMES.
"""
import re
import subprocess
import sys

NAMES = set("""
  Nova Wi-Fi Bluetooth App Center Caffeine Quick Look Settings Files Calendar Calculator Dictation Applications
  CachyOS Linux Arch KDE Plasma GNOME Quickshell Qt Nautilus Hyprland Flathub Flatpak AUR Steam Spotify Firefox
  Google Cloudflare Apple ID Latin English Open-Meteo Tesseract Nerd Font JetBrainsMono VS Code
  Sublime Text Neovim Zed Basic Calendar Intel NVIDIA Super Shift Ctrl Alt Return Esc Tab Space
  Delete Print Caps Lock January February March April May June July August September October
  November December Monday Tuesday Wednesday Thursday Friday Saturday Sunday
""".split())
# Do Not Disturb is unreadable in a sentence without them.
PHRASES = re.compile(r"Do Not Disturb|Text Editor|Login Manager|Settings → \w+|Open Software update")
# What shows a text: a property, a key of a list, a helper's words.
SHOWN = re.compile(r"""(?:\b(?:text|label|title|detail|hint|note|says|yes|no|accept|tooltipText|placeholderText|emptyText|name|displayName|description|message|question|placeholder|failure|trouble|error|empty)"?\s*[:=]|\b(?:same|say|refuse|ask)\(|\b(?:echo|say|die|fail|stop|osd|failed|nova-notification-send)\b|--(?:title|accept|button) )""")
# What a search finds an entry by is as people type it.
SEARCHED = re.compile(r'"(?:words|aliases)": \[[^]]*\]|"also": \{[^}]*\}')
BRITISH = re.compile(r"\b(?:colour|favourite|behaviour|recognis|synchronis|organis|customis|cancell(?:ed|ing)|centred|grey)\w*", re.I)
SHORT = re.compile(r"\b(?:can|don|isn|aren|won|couldn|doesn|didn|wasn|hasn|haven|shouldn|wouldn)['’]t\b", re.I)
# "Nova 2.1.0" is a version, "Nova 2" no name; a command may be nova-system-reboot.
JARGON = re.compile(r"(?<![\w-])(?:nova 2(?!\.?\d)|menu bar|passphrase|successfully|reboot(?:ed|ing)?|uninstall(?:ed|ing)?|please)\b", re.I)


def titled(text):
    """The words of <text> with a capital no sentence gives them."""
    # Out of a shell script's text goes what it puts in.
    text = PHRASES.sub("x", re.sub(r"\$\([^)]*\)|\$\w+", "", re.sub(r"\$\{[^}]*\}", "", text)))
    found = []
    for word in re.finditer(r"(?<=\s)[A-Z][a-z]+(?:-[A-Za-z]+)?\b", text):
        before = text[: word.start()].rstrip()
        if before and before[-1] not in ".:?!·“”(→…-" and word.group() not in NAMES:
            found.append(word.group())
    return found


def faults(path, line):
    if path.endswith((".md", ".html")):
        prose = re.sub(r"`[^`]*`|<[^>]*>|\]\([^)]*\)", " ", line)
        for what, rule in (("British spelling", BRITISH), ("jargon", JARGON), ("contraction", SHORT)):
            yield from ((what, hit.group()) for hit in rule.finditer(prose))
        return
    if re.match(r"\s*(?://|/?\*|#)", line):
        return
    line = SEARCHED.sub("", line)
    shown = SHOWN.search(line)
    strings = re.findall(r'"((?:[^"\\\n]|\\.)*)"', line)
    if not strings and not path.endswith((".qml", ".js", ".rs")):
        strings = re.findall(r"'([^'\n]*)'", line)
    for string in strings:
        if " " not in string:
            continue
        if "’" in string:
            yield "curly apostrophe", string
        if SHORT.search(string):
            yield "contraction", string
        if shown and (BRITISH.search(string) or JARGON.search(string)):
            yield "word", string
        if shown and titled(string):
            yield "capitals", string


files = sys.argv[1:] or subprocess.run(
    ["git", "ls-files", "src/shell/*.qml", "src/shell/*.js", "src/shell/*.json", "src/shell/*.sh", ":!*/emojis.json", "data/defaults/menu.jsonc", "data/hypr/keys/*.lua",
     "docs/*.md", "README.md", "site/index.html", "src/session/daemon/src/*.rs", "src/cli/bin", "src/apps/bin", "src/update/nova-*",
     "src/doctor/nova-doctor", "install.sh"],
    capture_output=True, text=True, check=True).stdout.split()
count = 0
for path in files:
    with open(path, encoding="utf-8") as file:
        for number, line in enumerate(file, 1):
            # A Rust file's tests come last.
            if path.endswith(".rs") and line.startswith("mod tests"):
                break
            for what, text in faults(path, line):
                print(f"{path}:{number}: {what}: {text}")
                count += 1
sys.exit(1 if count else 0)
