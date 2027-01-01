"""Does every text in the editors' themes read on what it is drawn on?

Given a theme's folder: prints each pair that is too faint, and fails.
A line of PAIRS is `text[,text] ground[,ground] least contrast`.
"""
import json
import sys

folder = sys.argv[1]

T3 = """
text canvas,surfaceRaised,secondary 4.5
textMuted canvas,surfaceRaised 4.5
toolbarForeground toolbar 4.5
mutedForeground muted 4.5
placeholder surfaceRaised 4.5
iconMuted,focus canvas 3
accentForeground accent 4.5
messageForeground messageSurface 4.5
messageActionForeground messageAction 4.5
errorForeground errorSurface 4.5
warningForeground warningSurface 4.5
updateForeground updateSurface 4.5
codeForeground codeBackground 4.5
searchMatchActiveForeground searchMatchActiveBackground 4.5
sidebarForeground sidebar,sidebarRowSelected 4.5
sidebarMutedForeground sidebar 4.5
terminalForeground terminalBackground 4.5
terminalCursor terminalBackground 3
"""
VSCODE = """
foreground,descriptionForeground,errorForeground,textLink.foreground,textPreformat.foreground editor.background,sideBar.background 4.5
editor.foreground editor.selectionBackground,editor.findMatchBackground,editor.findMatchHighlightBackground 4.5
editor.foreground editor.wordHighlightStrongBackground,editor.lineHighlightBackground 4.5
editor.foreground diffEditor.insertedTextBackground,diffEditor.removedTextBackground 4.5
editor.foreground merge.currentHeaderBackground,merge.incomingHeaderBackground 4.3
editorLineNumber.foreground,disabledForeground editor.background 2.5
editorLineNumber.activeForeground,debugConsole.errorForeground editor.background 4.5
editorError.foreground,editorWarning.foreground,editorInfo.foreground editor.background 3
activityBarBadge.foreground activityBarBadge.background 4.5
button.foreground button.background,button.hoverBackground 4.5
badge.foreground badge.background 4.5
gitDecoration.addedResourceForeground,gitDecoration.modifiedResourceForeground sideBar.background 4.5
gitDecoration.deletedResourceForeground,gitDecoration.renamedResourceForeground sideBar.background 4.5
gitDecoration.untrackedResourceForeground,gitDecoration.conflictingResourceForeground sideBar.background 4.5
gitDecoration.ignoredResourceForeground sideBar.background 3
list.errorForeground,list.warningForeground,list.highlightForeground sideBar.background 4.5
list.activeSelectionForeground,list.focusHighlightForeground list.activeSelectionBackground,list.focusBackground 4.5
input.placeholderForeground input.background 4.5
statusBar.foreground statusBar.background 4.5
statusBar.debuggingForeground statusBar.debuggingBackground 4.5
statusBarItem.errorForeground statusBarItem.errorBackground 4.5
statusBarItem.warningForeground statusBarItem.warningBackground 4.5
tab.activeForeground editor.background 4.5
tab.inactiveForeground tab.inactiveBackground 4.5
titleBar.inactiveForeground titleBar.inactiveBackground 4.5
terminal.foreground terminal.background,editor.selectionBackground 4.5
"""
ZED = """
text,text.muted,text.accent background,editor.background,elevated_surface.background 4.5
text element.selected,element.hover,ghost_element.selected,error.background,warning.background 4.5
text.placeholder background 4.5
created,deleted,modified,conflict,renamed,error,warning,success,info background,editor.background 4.5
error error.background 3.5
warning warning.background 3.5
success success.background 3.5
info info.background 3.5
ignored,hidden background 3
editor.foreground selection,search.match_background,search.active_match_background 4.5
editor.line_number editor.background 2.5
terminal.foreground terminal.background,selection 4.5
"""
CLAUDE = """
text,subtle,inactive,claude,permission,suggestion,briefLabelYou,planMode,autoAccept ground 4.5
bashBorder,ide,remember,merged,success,warning,error ground 4.5
text diffAdded,diffRemoved,diffAddedDimmed,diffRemovedDimmed,diffAddedWord,diffRemovedWord 4.3
text userMessageBackground,bashMessageBackgroundColor,memoryBackgroundColor,selectionBg 4.5
inverseText claude,permission,planMode,autoAccept,success,warning,error 4.5
"""


def parts(color):
    return [int(color[i:i + 2], 16) for i in range(1, len(color), 2)]


def over(color, ground):
    """What a color with an alpha looks like on a ground."""
    top, under = parts(color), parts(ground)
    alpha = top[3] / 255 if len(top) == 4 else 1
    return "#" + "".join(f"{round(t * alpha + u * (1 - alpha)):02x}" for t, u in zip(top, under))


def light(color):
    part = [c / 255 for c in parts(color)]
    part = [c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4 for c in part]
    return 0.2126 * part[0] + 0.7152 * part[1] + 0.0722 * part[2]


bad = []


def check(app, colors, base, pairs):
    for pair in filter(None, pairs.split("\n")):
        texts, grounds, least = pair.split()
        for ground in grounds.split(","):
            under = over(colors[ground], base)
            for text in texts.split(","):
                low, high = sorted((light(over(colors[text], under)), light(under)))
                contrast = (high + 0.05) / (low + 0.05)
                if contrast < float(least) - 0.05:
                    bad.append(f"{app}: {text} on {ground}: {contrast:.2f}")


def read(name):
    return json.load(open(f"{folder}/{name}"))


t3 = read("t3code.json")["colors"]
check("T3 Code", t3, t3["canvas"], T3)

vscode = read("vscode-theme.json")
colors = vscode["colors"]
code = {str(t["scope"]): t["settings"]["foreground"] for t in vscode["tokenColors"] if "foreground" in t["settings"]}
check("VS Code", colors, colors["editor.background"], VSCODE)
for name, color in code.items():
    both = {"code": color, **colors}
    check(f"VS Code {name}", both, colors["editor.background"],
          "code editor.background 4.5\ncode editor.selectionBackground 2.9")

style = read("zed.json")["themes"][0]["style"]
style["selection"] = style["players"][0]["selection"]
check("Zed", style, style["background"], ZED)
for name, look in style["syntax"].items():
    if "color" in look:
        check(f"Zed {name}", {"code": look["color"], **style}, style["editor.background"],
              "code editor.background 4.5\ncode selection 2.9")

# Claude Code draws on the terminal's own ground, which is the editors' too.
claude = {**read("claude.json")["overrides"], "ground": style["editor.background"]}
check("Claude Code", claude, claude["ground"], CLAUDE)

print("\n".join(bad))
sys.exit(bool(bad))
