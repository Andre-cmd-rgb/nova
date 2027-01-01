#!/usr/bin/env python3
"""Who owns which file, and what a change must test.

  ci/areas.py check                 every file has one owner
  ci/areas.py owner <file>...       its owner
  ci/areas.py files <area>          the files an area owns
  ci/areas.py strays <area> <base>  files changed since <base> that are another area's
  ci/areas.py tests <area>          the area's own unit and QML tests
  ci/areas.py touched <base>        the areas of the files changed since <base>

ci/areas/<area> has a pattern a line; * matches / too. Where several match,
the longest pattern (its fixed characters) wins, so `a/b/*` beats `a/*`.
"""
import fnmatch
import pathlib
import subprocess
import sys

root = pathlib.Path(__file__).resolve().parent.parent
rules = []
for file in sorted((root / "ci/areas").iterdir()):
    for line in file.read_text().splitlines():
        line = line.strip()
        if line and not line.startswith("#"):
            rules.append((len(line.replace("*", "")), line, file.name))
rules.sort(reverse=True)


def owner(path):
    for _, pattern, area in rules:
        if fnmatch.fnmatchcase(path, pattern):
            return area
    return None


def git(*args):
    out = subprocess.run(["git", "-C", str(root), *args], check=True, capture_output=True, text=True).stdout
    return [line for line in out.splitlines() if line]


def tracked():
    return git("ls-files")


def main():
    what, *args = sys.argv[1:] or ["help"]
    if what == "check":
        lost = [path for path in tracked() if owner(path) is None]
        for path in lost:
            print(f"{path}: in no area (ci/areas)", file=sys.stderr)
        return 1 if lost else 0
    if what == "owner":
        for path in args:
            print(owner(path) or "-", path)
        return 0
    if what == "files":
        print("\n".join(path for path in tracked() if owner(path) == args[0]))
        return 0
    if what == "strays":
        area, base = args
        strays = [path for path in git("diff", "--name-only", f"{base}...HEAD") if owner(path) not in (area, None)]
        for path in strays:
            print(f"{path}: belongs to {owner(path)}, not {area}", file=sys.stderr)
        return 1 if strays else 0
    if what == "touched":
        changed = git("diff", "--name-only", f"{args[0]}...HEAD")
        print("\n".join(sorted({owner(path) for path in changed} - {None})))
        return 0
    if what == "tests":
        for path in tracked():
            if owner(path) == args[0] and (path.endswith(".bats") or path.endswith("-test.qml")):
                print(path)
        return 0
    print(__doc__)
    return 2


sys.exit(main())
