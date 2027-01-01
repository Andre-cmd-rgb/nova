#!/usr/bin/env python3
"""A real Firefox under a headless sway, driven over Marionette.

  firefox.py dark|light|plain|live <theme folder> <profile>

Run in a D-Bus session of its own, one that starts no services, with HOME and
the XDG folders in a scratch.
Each scene checks colours and sizes, and keeps pictures in $NOVA_SHOTS/firefox.
"""
import json
import os
import pathlib
import re
import socket
import subprocess
import sys
import time

scene, theme, profile = sys.argv[1], pathlib.Path(sys.argv[2]), pathlib.Path(sys.argv[3])
shots = pathlib.Path(os.environ.get("NOVA_SHOTS", "/tmp/nova-shots")) / "firefox"
shots.mkdir(parents=True, exist_ok=True)
runtime = pathlib.Path(os.environ["XDG_RUNTIME_DIR"])
failed = []


def colors_of(folder):
    return dict(re.findall(r'^(\w+)\s*=\s*"(#[0-9a-fA-F]{6})"', (folder / "colors.toml").read_text(), re.M))


palette = colors_of(theme)
light = colors_of(pathlib.Path(__file__).parents[3] / "theme/palettes/catppuccin-latte")


def check(what, ok, saw=""):
    print(("ok   " if ok else "FAIL ") + what + ("" if ok else f": {saw}"))
    if not ok:
        failed.append(what)


def rgb(color):
    """A computed colour, or #rrggbb, as three numbers from 0 to 255."""
    if color.startswith("#"):
        return tuple(int(color[i:i + 2], 16) for i in (1, 3, 5))
    numbers = [float(n) for n in re.findall(r"[\d.]+", color.replace("srgb", ""))]
    return tuple(round(n * 255) for n in numbers[:3]) if color.startswith("color(") else tuple(round(n) for n in numbers[:3])


def step(what, act):
    """One part of a scene: what goes wrong in it does not keep the rest from running."""
    try:
        act()
    except (RuntimeError, TypeError, ValueError) as error:
        check(what, False, error)


def wait(what, ready, seconds=30):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        value = ready()
        if value:
            return value
        time.sleep(0.1)
    raise RuntimeError(f"{what}: not within {seconds} s")


def gtk(name):
    subprocess.run(["gsettings", "set", "org.gnome.desktop.interface", "gtk-theme", name], check=True)


class Firefox:
    def __init__(self):
        self.log = open(shots / f"{scene}.log", "w")
        self.process = subprocess.Popen(
            ["firefox", "-P", "p", "--marionette", "about:blank"], stdout=self.log, stderr=self.log,
            env={**os.environ, "MOZ_REMOTE_ALLOW_SYSTEM_ACCESS": "1"})
        self.socket = wait("Firefox", self.connect, 60)
        self.buffer = b""
        self.read()
        self.number = 0
        self.call("WebDriver:NewSession", {"capabilities": {"alwaysMatch": {"acceptInsecureCerts": True}}})
        self.call("WebDriver:SetTimeouts", {"script": 20000})

    def connect(self):
        try:
            return socket.create_connection(("127.0.0.1", 2828), 30)
        except OSError:
            if self.process.poll() is not None:
                sys.exit(f"FAIL Firefox ended: {self.process.returncode}")
            return None

    def read(self):
        while b":" not in self.buffer:
            self.buffer += self.socket.recv(65536)
        size, rest = self.buffer.split(b":", 1)
        while len(rest) < int(size):
            rest += self.socket.recv(65536)
        self.buffer = rest[int(size):]
        return json.loads(rest[:int(size)])

    def call(self, name, arguments=None):
        self.number += 1
        text = json.dumps([0, self.number, name, arguments or {}]).encode()
        self.socket.sendall(str(len(text)).encode() + b":" + text)
        _, _, error, value = self.read()
        if error:
            raise RuntimeError(f"{name}: {error['error']}: {error['message']}")
        return value["value"] if isinstance(value, dict) and "value" in value else value

    def script(self, context, text):
        self.call("Marionette:SetContext", {"value": context})
        return self.call("WebDriver:ExecuteScript", {"script": text, "args": []})

    def chrome(self, text):
        return self.script("chrome", "const win = Services.wm.getMostRecentWindow('navigator:browser'); const doc = win.document;" + text)

    def page(self, text):
        return self.script("content", text)

    def visit(self, url):
        self.call("Marionette:SetContext", {"value": "content"})
        self.call("WebDriver:Navigate", {"url": url})

    def style(self, selector, name):
        """Computed, a colour of a custom property too."""
        if name.startswith("--"):
            return self.chrome(
                f"const p = doc.createElement('div'); p.style.color = 'var({name})'; doc.querySelector({selector!r}).append(p);"
                "const c = win.getComputedStyle(p).color; p.remove(); return c")
        return self.chrome(f"return win.getComputedStyle(doc.querySelector({selector!r})).getPropertyValue({name!r})")

    def box(self, selector):
        return self.chrome(f"const b = doc.querySelector({selector!r}).getBoundingClientRect(); return [b.x, b.y, b.width, b.height]")

    def shot(self, name):
        time.sleep(0.7)
        subprocess.run(["grim", str(shots / f"{scene}-{name}.png")], check=True)

    def quit(self):
        self.process.terminate()
        self.process.wait(20)


# No questions, no news and no network: each picture shows the same.
PREFS = """
user_pref("app.normandy.enabled", false);
user_pref("browser.aboutwelcome.enabled", false);
user_pref("browser.preonboarding.enabled", false);
user_pref("browser.shell.checkDefaultBrowser", false);
user_pref("browser.startup.homepage_override.mstone", "ignore");
user_pref("datareporting.policy.dataSubmissionEnabled", false);
user_pref("network.proxy.http", "127.0.0.1");
user_pref("network.proxy.http_port", 9);
user_pref("network.proxy.ssl", "127.0.0.1");
user_pref("network.proxy.ssl_port", 9);
user_pref("network.proxy.type", 1);
user_pref("termsofuse.bypassNotification", true);
"""


def schemas():
    """GSettings' schemas, compiled here: CI's image has them as XML alone."""
    folder = runtime / "schemas"
    folder.mkdir()
    subprocess.run(["glib-compile-schemas", f"--targetdir={folder}", "/usr/share/glib-2.0/schemas"], check=True)
    os.environ.update(GSETTINGS_SCHEMA_DIR=str(folder), GSETTINGS_BACKEND="keyfile")


def start_sway():
    config = runtime / "sway.conf"
    config.write_text("output HEADLESS-1 resolution 1280x800\ndefault_border none\n")
    sway = subprocess.Popen(
        ["sway", "-c", str(config)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        env={**os.environ, "WLR_BACKENDS": "headless", "WLR_RENDERER": "pixman", "WLR_LIBINPUT_NO_DEVICES": "1"})
    os.environ["WAYLAND_DISPLAY"] = wait(
        "sway", lambda: next((p.name for p in runtime.glob("wayland-*") if p.suffix != ".lock"), None))
    return sway


def gtk_theme(name, colors):
    """A GTK 3 theme with a palette's colours, as Nova's session has one."""
    folder = pathlib.Path(os.environ["HOME"]) / ".local/share/themes" / name / "gtk-3.0"
    folder.mkdir(parents=True)
    names = {
        "background": ["accent_fg", "window_bg", "view_bg", "headerbar_bg", "popover_bg"],
        "foreground": ["window_fg", "view_fg", "headerbar_fg", "popover_fg"],
        "accent": ["accent_bg", "accent"],
    }
    base = "adw-gtk3-dark" if name.endswith("-dark") else "adw-gtk3"
    (folder / "gtk.css").write_text(f'@import url("/usr/share/themes/{base}/gtk-3.0/gtk.css");\n' + "".join(
        f"@define-color {color}_color {colors[key]};\n" for key in names for color in names[key]))


FRAME = """<title>A frame</title><p>A page with a frame of its own colours:</p>
<iframe srcdoc="<style>:root { --text-color: darkgreen } p { color: var(--text-color) }</style><p>In the frame"></iframe>"""
PAGE = "<title>A page</title><body style='font: 20px sans-serif'><h1>A page</h1><p>Some text.</p><input value=field> <button>Button</button>"


def colours(firefox):
    for selector, name, key in [
        ("#navigator-toolbox", "--toolbox-background-color", "background"),
        ("#nav-bar", "background-color", "background"),
        ("#nav-bar", "color", "foreground"),
        ("#nav-bar", "--color-accent-primary", "accent"),
    ]:
        saw = firefox.style(selector, name)
        check(f"{selector}'s {name} is the theme's {key}", rgb(saw) == rgb(palette[key]), f"{saw}, not {palette[key]}")
    if scene == "live":
        saw = firefox.style("#nav-bar", "--link-color")
        check("links have the GTK theme's accent", rgb(saw) == rgb(palette["accent"]), saw)
    saw = firefox.style(".tabbrowser-tab[selected] .tab-background", "background-color")
    apart = sum(abs(a - b) for a, b in zip(rgb(saw), rgb(palette["background"])))
    check("the tab in use stands out", apart >= 40, f"{saw} on {palette['background']}")


def one_row(firefox):
    bar, strip = firefox.box("#nav-bar"), firefox.box("#navigator-toolbox")
    check("one tab open: one row", strip[3] <= bar[3] + 2 <= 42, f"toolbox {strip}, nav-bar {bar}")
    plus, menu, star = firefox.box("#new-tab-button"), firefox.box("#PanelUI-menu-button"), firefox.box("#urlbar")
    check("the New Tab button stands before the menu button",
          plus[2] > 20 and star[0] + star[2] <= plus[0] + 1 and plus[0] + plus[2] <= menu[0] + 1 and menu[0] + menu[2] <= 1280,
          f"address {star}, new tab {plus}, menu {menu}")
    at = [plus[0] + plus[2] / 2, plus[1] + plus[3] / 2]
    hit = firefox.chrome(f"return doc.elementFromPoint({at[0]}, {at[1]})?.closest('toolbarbutton')?.id")
    check("and takes the click", hit == "new-tab-button", hit)
    middle = [x + width / 2 for x, _, width, _ in (firefox.box(f"#{name} .toolbarbutton-icon") for name in (
        "unified-extensions-button", "new-tab-button", "PanelUI-menu-button"))]
    check("the buttons stand as far apart as each other", abs(middle[0] + middle[2] - 2 * middle[1]) <= 1, middle)
    line = firefox.style("#nav-bar", "border-top-style")
    check("there is no line above the row", line == "none", line)


def strip_shown(firefox):
    return firefox.box("#TabsToolbar")[2] > 200


def menu_bar(firefox):
    """As the Alt key shows it."""
    firefox.chrome("doc.getElementById('toolbar-menubar').removeAttribute('inactive')")
    firefox.shot("menu-bar")
    menus, bar = firefox.box("#toolbar-menubar"), firefox.box("#nav-bar")
    check("the menu bar comes above the address bar", menus[3] > 10 and menus[1] + menus[3] <= bar[1] + 1, f"{menus}, {bar}")
    firefox.chrome("doc.getElementById('toolbar-menubar').setAttribute('inactive', 'true')")


def own_button(firefox):
    firefox.chrome("win.CustomizableUI.addWidgetToArea('print-button', 'TabsToolbar')")
    firefox.shot("own-button")
    check("a button the person put among the tabs is there", strip_shown(firefox) and firefox.box("#print-button")[2] > 16,
          firefox.box("#print-button"))
    firefox.chrome("win.CustomizableUI.removeWidgetFromArea('print-button')")


def another_firefox(firefox):
    """Two tabs, and one thing by another name, as a later version may have it."""
    for selector, off, on in [
        (".tabbrowser-tab", "node.classList.remove('tabbrowser-tab')", "node.classList.add('tabbrowser-tab')"),
        ("#tabbrowser-arrowscrollbox", "node.id = 'other'", "node.id = 'tabbrowser-arrowscrollbox'"),
    ]:
        firefox.chrome(f"win.novaNodes = [...doc.querySelectorAll({selector!r})]; for (const node of win.novaNodes) {off}")
        shown = strip_shown(firefox)
        firefox.chrome(f"for (const node of win.novaNodes) {on}")
        check(f"with no {selector} the tab strip stays", shown)
    firefox.chrome("doc.documentElement.style.setProperty('--toolbarbutton-padding-inner-compact', 'initial')")
    height = firefox.box("#back-button .toolbarbutton-icon")[3]
    firefox.chrome("doc.documentElement.style.removeProperty('--toolbarbutton-padding-inner-compact')")
    check("with no compact size the buttons keep theirs", height >= 24, height)


def pages_apart(firefox):
    """What is no page of Firefox's own, or has colours that warn, is left as it is."""
    firefox.visit(f"file://{os.environ['HOME']}/frame.html")
    saw = firefox.page("const d = document.querySelector('iframe').contentDocument; return d.defaultView.getComputedStyle(d.querySelector('p')).color")
    check("a website's frame keeps its colours", rgb(saw) == (0, 100, 0), saw)
    firefox.chrome("""win.gBrowser.loadURI(Services.io.newURI('about:blocked?e=deceptiveBlocked&u=http%3A//example.com/&o=1'),
      { triggeringPrincipal: Services.scriptSecurityManager.getSystemPrincipal() })""")
    time.sleep(1.5)
    firefox.shot("blocked")
    url, saw = firefox.page("return [document.documentURI, getComputedStyle(document.documentElement).backgroundColor]")
    check("a warning keeps its red", url.startswith("about:blocked") and rgb(saw)[0] > 2 * rgb(saw)[1], f"{url}: {saw}")
    firefox.visit(f"file://{os.environ['HOME']}/page.html")


def unfocused(firefox):
    """A second window: the first one's New Tab button is no fainter than its row."""
    firefox.chrome("win.novaFirst = true; win.OpenBrowserWindow()")
    wait("a second window", lambda: firefox.chrome("return !win.novaFirst && win.gBrowserInit?.delayedStartupFinished"))
    firefox.shot("unfocused")
    saw = firefox.chrome("""
      const first = [...Services.wm.getEnumerator('navigator:browser')].find(window => window.novaFirst);
      return first.getComputedStyle(first.document.getElementById('TabsToolbar')).opacity""")
    check("an unfocused window's New Tab button is as clear as the others", float(saw) == 1, saw)
    firefox.chrome("win.close()")
    wait("the first window", lambda: firefox.chrome("return !!win.novaFirst"))


def tabs(firefox):
    firefox.chrome("doc.getElementById('new-tab-button').click()")
    wait("a second tab", lambda: firefox.chrome("return win.gBrowser.visibleTabs.length") == 2)
    time.sleep(0.5)
    strip, bar = firefox.box("#TabsToolbar"), firefox.box("#nav-bar")
    check("two tabs open: the tab strip is back, above", strip[3] >= 28 and bar[1] >= strip[3] - 1, f"{strip}, {bar}")
    check("both rows are low", strip[3] + bar[3] <= 76, f"{strip[3]} + {bar[3]}")
    firefox.shot("new-tab")
    step("another Firefox", lambda: another_firefox(firefox))
    firefox.chrome("""
      for (const url of ['about:preferences', 'about:addons', 'about:blank'])
        win.gBrowser.addTab(url, { triggeringPrincipal: Services.scriptSecurityManager.getSystemPrincipal() });
      win.gBrowser.selectedTab = win.gBrowser.tabs[0];""")
    firefox.shot("tabs")


def surfaces(firefox):
    for name, show, hide in [
        ("menu", "win.PanelUI.show()", "win.PanelUI.hide()"),
        ("address", "win.gURLBar.focus(); win.gURLBar.search('a')", "win.gURLBar.view.close(); win.gURLBar.blur()"),
        ("context", "doc.getElementById('contentAreaContextMenu').openPopupAtScreen(300, 300, true)",
         "doc.getElementById('contentAreaContextMenu').hidePopup()"),
        ("sidebar", "win.SidebarController.show('viewHistorySidebar')", "win.SidebarController.hide()"),
        ("settings", "win.gBrowser.selectedTab = win.gBrowser.tabs[2]", "win.gBrowser.selectedTab = win.gBrowser.tabs[3]"),
        ("addons", "", "win.gBrowser.selectedTab = win.gBrowser.tabs[0]"),
    ]:
        def act(name=name, show=show, hide=hide):
            firefox.chrome(show)
            time.sleep(0.8)
            firefox.shot(name)
            if name == "context":
                saw = firefox.style("#contentAreaContextMenu > menuitem:not([hidden], [disabled])", "color")
                check("a menu's text is the theme's foreground", rgb(saw) == rgb(palette["foreground"]), saw)
            firefox.chrome(hide)
        step(name, act)


def pages(firefox):
    seen = 0
    firefox.call("Marionette:SetContext", {"value": "content"})
    for handle in firefox.call("WebDriver:GetWindowHandles"):
        firefox.call("WebDriver:SwitchToWindow", {"handle": handle, "focus": False})
        url = firefox.page("return location.href")
        if url.startswith(("about:newtab", "about:home", "about:preferences", "about:addons")):
            seen += 1
            for name, key in [("background-color-canvas", "background"), ("text-color", "foreground"), ("color-accent-primary", "accent"), ("link-color", "accent")]:
                saw = firefox.page(
                    f"const p = document.createElement('div'); p.style.color = 'var(--{name})'; document.body.append(p);"
                    "const c = getComputedStyle(p).color; p.remove(); return c")
                check(f"{url}'s {name} is the theme's {key}", rgb(saw) == rgb(palette[key]), f"{saw}, not {palette[key]}")
    check("Firefox's own pages were there", seen >= 2, seen)


def private(firefox):
    firefox.chrome("win.OpenBrowserWindow({ private: true })")
    wait("a private window", lambda: firefox.chrome(
        "return doc.documentElement.getAttribute('privatebrowsingmode') === 'temporary' && win.gBrowserInit?.delayedStartupFinished"))
    firefox.shot("private")
    strip, bar = firefox.box("#TabsToolbar"), firefox.box("#nav-bar")
    check("a private window keeps its tab strip", strip[3] >= 28 and bar[1] >= strip[3] - 1, f"{strip}, {bar}")


def chosen(firefox):
    """A theme chosen in Firefox, one with colours for the new tab too."""
    firefox.chrome("""
      const { BuiltInThemes } = ChromeUtils.importESModule('resource:///modules/BuiltInThemes.sys.mjs');
      const { AddonManager } = ChromeUtils.importESModule('resource://gre/modules/AddonManager.sys.mjs');
      return BuiltInThemes.ensureBuiltInThemes().then(() => AddonManager.getAddonByID('firefox-alpenglow@mozilla.org')).then(a => a.enable())""")
    firefox.chrome("doc.getElementById('new-tab-button').click()")
    time.sleep(1)
    firefox.shot("chosen")
    saw = firefox.style("#nav-bar", "--toolbox-background-color")
    check("a theme chosen in Firefox keeps its window", rgb(saw) != rgb(palette["background"]), saw)
    firefox.call("Marionette:SetContext", {"value": "content"})
    for handle in firefox.call("WebDriver:GetWindowHandles"):
        firefox.call("WebDriver:SwitchToWindow", {"handle": handle, "focus": False})
        if firefox.page("return location.href").startswith("about:newtab"):
            saw = firefox.page("return getComputedStyle(document.body).backgroundColor")
            check("and its new tab", rgb(saw) != rgb(palette["background"]), saw)


def themed(firefox):
    firefox.visit(f"file://{os.environ['HOME']}/page.html")
    firefox.chrome("doc.documentElement.removeAttribute('remotecontrol')")
    step("one row", lambda: one_row(firefox))
    firefox.shot("one-tab")
    step("colours", lambda: colours(firefox))
    if scene == "dark":
        step("menu bar", lambda: menu_bar(firefox))
        step("own button", lambda: own_button(firefox))
    step("pages apart", lambda: pages_apart(firefox))
    step("tabs", lambda: tabs(firefox))
    surfaces(firefox)
    step("pages", lambda: pages(firefox))
    step("private", lambda: private(firefox))
    if scene == "dark":
        firefox.chrome("win.close()")
        step("chosen", lambda: chosen(firefox))


def plain(firefox):
    firefox.visit(f"file://{os.environ['HOME']}/page.html")
    firefox.shot("one-tab")
    saw = firefox.style("#nav-bar", "background-color")
    check("none of the theme's colours", rgb(saw) != rgb(palette["background"]), saw)
    check("Firefox's own two rows", firefox.box("#nav-bar")[1] > 28, firefox.box("#nav-bar"))


def live(firefox):
    """Nova's GTK theme, and another one, a light one, while Firefox is open."""
    global palette
    firefox.visit(f"file://{os.environ['HOME']}/page.html")
    firefox.chrome("doc.documentElement.removeAttribute('remotecontrol')")
    one_row(firefox)
    firefox.shot("one-tab")
    unfocused(firefox)
    tabs(firefox)
    colours(firefox)
    pages(firefox)
    palette = light
    gtk("NovaB")
    wait("the next theme", lambda: rgb(firefox.style("#nav-bar", "background-color")) == rgb(palette["background"]), 10)
    firefox.shot("next")
    colours(firefox)
    pages(firefox)
    surfaces(firefox)


def main():
    (profile / "prefs.js").write_text(PREFS)
    pathlib.Path(os.environ["HOME"], "page.html").write_text(PAGE)
    pathlib.Path(os.environ["HOME"], "frame.html").write_text(FRAME)
    schemas()
    sway = start_sway()
    subprocess.run(["gsettings", "set", "org.gnome.desktop.wm.preferences", "button-layout", ":"], check=True)
    gtk("adw-gtk3" if scene == "light" else "adw-gtk3-dark")
    if scene == "live":
        gtk_theme("NovaA-dark", palette)
        gtk_theme("NovaB", light)
        gtk("NovaA-dark")
    if scene == "plain":
        subprocess.run([os.environ["NOVA_TEST_SCRIPT"]], check=True)
    firefox = Firefox()
    try:
        step(scene, lambda: {"plain": plain, "live": live}.get(scene, themed)(firefox))
    finally:
        firefox.quit()
        sway.terminate()
        sway.wait(10)
    return 1 if failed else 0


sys.exit(main())
