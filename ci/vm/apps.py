"""Other people's apps in Nova: beside KDE the ones CachyOS brings with it, and on
a computer with Nova alone the ones most people get next. Each is opened as the
menu opens it, pictured, and asked for a file; what every kind of file and link
opens in; an open app in the next theme; what an app says of itself in the bar."""
import json
import shlex
import subprocess
import time

import scenes
from computer import USER
from scenes import put

HOME = f"/home/{USER}"

FILES = f"""
cd {HOME}; mkdir -p Pictures Videos Music Documents Downloads
ffmpeg -v error -y -f lavfi -i testsrc2=s=1600x1000 -frames:v 1 Pictures/Harbour.png
ffmpeg -v error -y -f lavfi -i gradients=s=1600x1000:c0=0x7fd1c7:c1=0x27485c -frames:v 1 Pictures/Beach.jpg
ffmpeg -v error -y -f lavfi -i testsrc2=s=1280x720:d=20 -f lavfi -i sine=d=20 -pix_fmt yuv420p Videos/Trip.mp4
ffmpeg -v error -y -f lavfi -i sine=d=20 Music/Song.mp3
rsvg-convert -f pdf -o Documents/Ticket.pdf /run/vm/ticket.svg
python3 -c 'import shutil; shutil.make_archive("Downloads/Photos", "zip", "Pictures")'
chown -R {USER}:{USER} {HOME}
"""
TICKET = """<svg xmlns="http://www.w3.org/2000/svg" width="595" height="842" font-family="Inter" font-size="14">
<text x="60" y="100" font-size="28" font-weight="bold">Boarding pass</text>
<text x="60" y="140">Harbour line, 09:40, pier 4</text><rect x="60" y="180" width="200" height="200" fill="none" stroke="black" stroke-width="4"/></svg>"""

# What a person expects each to open in, on a KDE computer they chose nothing on.
OPENS_IN = {
    "image/png": "gwenview", "image/jpeg": "gwenview", "image/webp": "gwenview", "image/gif": "gwenview", "image/svg+xml": "gwenview", "image/avif": "gwenview",
    "text/plain": "kate", "text/markdown": "kate", "application/json": "kate", "text/x-python": "kate", "application/x-shellscript": "kate", "text/csv": "kate|calc",
    "application/pdf": "okular", "application/zip": "ark", "application/x-compressed-tar": "ark", "inode/directory": "dolphin",
    "video/mp4": "haruna|mpv", "audio/mpeg": "haruna|mpv", "audio/flac": "haruna|mpv",
    "text/html": "firefox", "x-scheme-handler/https": "firefox",
}
# The same where Nova brought its own.
OPENS_ALONE = {kind: {"gwenview": "loupe", "kate": "texteditor", "kate|calc": "texteditor", "ark": "nautilus", "dolphin": "nautilus", "haruna|mpv": "mpv"}.get(wanted, wanted)
               for kind, wanted in OPENS_IN.items() if wanted != "okular"}

# What CachyOS starts in every desktop and Nova does itself (nova-session-ready).
THEIRS = {
    "Cachy-Update's icon": r"app-arch\x2dupdate\x2dtray@autostart.service",
    "CachyOS's welcome": r"app-cachyos\x2dhello@autostart.service",
    "what Limine says of snapshots": r"app-limine\x2dsnapper\x2dnotify@autostart.service",
}


# What each app in the tray says of its icon.
TRAY = """busctl --user --json=short get-property org.kde.StatusNotifierWatcher /StatusNotifierWatcher org.kde.StatusNotifierWatcher \\
RegisteredStatusNotifierItems | jq -r '.data[]' | while read -r icon; do echo "== $icon"
for name in Id Title ToolTip IconName IconThemePath; do echo "$name: $(busctl --user get-property "${icon%%/*}" "/${icon#*/}" org.kde.StatusNotifierItem "$name" 2>&1)"; done; done"""


def theirs(vm):
    """Which of them were started since the login, whether the daily look for
    updates is on, and the entries in the home that start programs."""
    vm.wait("/run/vm/as 'systemctl --user is-active xdg-desktop-autostart.target'", 40, "the programs that start by themselves")
    time.sleep(6)
    started = {what for what, unit in THEIRS.items()
               if vm.me(f"systemctl --user show -P ExecMainStartTimestampMonotonic '{unit}'", check=False).strip() not in ("", "0")}
    if vm.me("systemctl --user is-active arch-update.timer", check=False).strip() == "active":
        started.add("Cachy-Update's daily look")
    return started, vm.me("cd ~/.config/autostart 2>/dev/null && tail -n +1 *", check=False)


def clients(vm):
    return [window for window in json.loads(vm.me("hyprctl -j clients")) if window["mapped"]]


def see(vm, name, still=True):
    """A picture, and what Hyprland says of the windows on it."""
    file = vm.shot(name, still)
    with (vm.texts / "windows.txt").open("a") as out:
        out.write(f"== {file.stem}\n")
        for window in clients(vm):
            out.write("  {class} | {title} | {at} {size} | floating {floating} | x11 {xwayland} | full {fullscreen} | {tags}\n".format(**window))
    return file


def start(vm, command, timeout=60):
    """Opens it as the menu would, and waits for a window of its own."""
    before = {window["address"] for window in clients(vm)}
    vm.me(f"setsid -f nova-launch -- {command} >>/tmp/apps.log 2>&1")
    end = time.time() + timeout
    while time.time() < end:
        new = [window for window in clients(vm) if window["address"] not in before]
        if new:
            time.sleep(1.5)
            return new[0]
        time.sleep(0.4)
    vm.check(f"{command} opens", f"no window within {timeout} s")
    see(vm, f"{command} did not open")
    return None


def close_all(vm):
    for _ in range(6):
        if not clients(vm):
            return
        vm.me("nova-hyprland-window-close-all", check=False)
        time.sleep(1)
    vm.me("hyprctl -j clients | jq -r '.[].pid' | xargs -r kill -9", check=False)
    time.sleep(1)


def asks_for_a_file(vm, name, keys="ctrl+o"):
    """That the file dialog is Nova's, or looks as if it were."""
    before = {window["address"] for window in clients(vm)}
    vm.key(keys)
    end = time.time() + 10
    new = []
    while time.time() < end and not new:
        time.sleep(0.4)
        new = [window for window in clients(vm) if window["address"] not in before]
    see(vm, f"{name} asks for a file")
    if name.startswith("libreoffice"):  # it has its own alone
        bar = 32
        vm.check(f"{name}: its file dialog leaves the bar free", "" if new and new[0]["floating"] and new[0]["at"][1] > bar else str(new))
    else:
        vm.check(f"{name}: its file dialog is Nova's", "" if new and new[0]["class"] == "org.quickshell" else f"{new and (new[0]['class'], new[0]['title'])}")
    vm.key("escape", 0.8)


def one(vm, name, command, keys=None, then=(), welcome=False):
    """<welcome>: whether it greets a new person with a window that takes the keys."""
    window = start(vm, command)
    if window:
        see(vm, name)
        if welcome:
            vm.key("escape", 1.5)
        if keys:
            asks_for_a_file(vm, name, keys)
        for what, key in then:
            vm.key(key, 1)
            see(vm, f"{name} {what}")
            vm.key("escape", 0.6)
    close_all(vm)


def ready(vm, packages, in_plasma=None):
    """In Nova, with the packages and the files: beside KDE with something to do
    in that first, else on a computer that had no desktop."""
    vm.run("pacman -Syu --noconfirm --needed " + packages, 900)
    vm.run("systemctl --global enable arch-update.timer")  # as on a CachyOS that came with it
    vm.install(picture=False)
    vm.run("timedatectl set-ntp false; date -s 10:24")
    for name, said in scenes.DOCUMENTS.items():
        put(vm, f"Documents/{name}", said)
    (vm.share / "ticket.svg").write_text(TICKET)
    vm.run(FILES, 120)
    vm.reboot()
    vm.run(scenes.BATTERY + "; date -s 10:24", check=False)
    if in_plasma:
        # KDE once, as on any such computer; its login screen has no choice to remember before.
        vm.log_in("plasma")
        time.sleep(5)
        vm.still(20)
        in_plasma(vm)
        vm.choose("nova")
        vm.log_out("busctl --user call org.kde.Shutdown /Shutdown org.kde.Shutdown logout")
    vm.log_in()
    time.sleep(3)
    see(vm, "first login")
    close_all(vm)
    scenes.sharp(vm)


def opens(vm, apps):
    """Each kind of file and link, in the app for it."""
    wrong = []
    for kind, wanted in apps.items():
        said = vm.me(f"LC_ALL=C gio mime {shlex.quote(kind)} | head -1", check=False).strip()
        found = said.rpartition(": ")[2].lower()
        if not any(name in found for name in wanted.split("|")):
            wrong.append(f"{kind} opens in {found or 'nothing'}, not {wanted}")
    vm.check("files open in the app for them", "\n".join(wrong))


def apps(vm):
    beside = []
    ready(vm, "okular libreoffice-fresh code alacritty kdeconnect haruna gwenview kate ark cachy-update cachyos-hello",
          lambda vm: beside.extend(theirs(vm)))
    everything = {*THEIRS, "Cachy-Update's daily look"}
    vm.check("in Plasma, what CachyOS starts starts as ever", "\n".join(f"{what} did not" for what in sorted(everything - beside[0])))
    started, entries = theirs(vm)
    vm.check("in Nova, nothing of CachyOS's starts that Nova does itself", "\n".join(sorted(started)))
    vm.check("and nothing in the home says so", "" if entries == beside[1] else entries)
    vm.run("logger -t limine-snapper-sync -p err 'Not enough free space on /boot for snapshot 12'")
    vm.me("/usr/lib/nova/nova-snapshots")
    see(vm, "a snapshot the boot menu could not take")
    vm.text("entries.txt", vm.run("ls /usr/share/applications; pacman -Q", check=False))
    opens(vm, OPENS_IN)
    vm.text("nova apps.txt", vm.me("nova-settings state apps 2>&1; nova default browser; nova default editor; nova default terminal", check=False))

    one(vm, "dolphin", f"org.kde.dolphin.desktop {HOME}", then=[("properties", "alt+enter"), ("its menu", "alt+m"), ("settings", "ctrl+shift+comma")])
    one(vm, "konsole", "org.kde.konsole.desktop", "ctrl+shift+s")
    one(vm, "kate", f"org.kde.kate.desktop '{HOME}/Documents/Exhibition.md'", "ctrl+o", [("settings", "ctrl+shift+comma")])
    one(vm, "gwenview", f"org.kde.gwenview.desktop {HOME}/Pictures/Harbour.png", "ctrl+o")
    one(vm, "haruna", f"org.kde.haruna.desktop {HOME}/Videos/Trip.mp4", "ctrl+o")
    one(vm, "okular", f"org.kde.okular.desktop {HOME}/Documents/Ticket.pdf", "ctrl+o")
    one(vm, "ark", f"org.kde.ark.desktop {HOME}/Downloads/Photos.zip", "ctrl+o", [("extracts", "ctrl+e")])
    one(vm, "kde connect", "org.kde.kdeconnect.app.desktop")
    one(vm, "alacritty", "Alacritty.desktop")
    one(vm, "firefox", "firefox.desktop https://cachyos.org", "ctrl+o")
    one(vm, "vs code", f"code-oss.desktop {HOME}/Documents", "ctrl+o", welcome=True)
    one(vm, "libreoffice writer", "libreoffice-writer.desktop", "ctrl+o", welcome=True)
    start(vm, f"libreoffice-calc.desktop {HOME}/Documents/Prices.csv")
    see(vm, "libreoffice calc")
    asks = [window for window in clients(vm) if window["class"] == "soffice"]
    vm.check("LibreOffice's question about a text file floats", "" if asks and all(window["floating"] for window in asks) else str(clients(vm)))
    close_all(vm)
    one(vm, "cachyos hello", "cachyos-hello.desktop")
    one(vm, "package installer", "cachyos-pi.desktop")
    one(vm, "arch-update", "arch-update.desktop")
    one(vm, "kwrite", "org.kde.kwrite.desktop")
    one(vm, "system settings", "systemsettings.desktop")

    # Open windows in the next theme, and the one after.
    for command in (f"org.kde.dolphin.desktop {HOME}", "org.kde.konsole.desktop", f"org.kde.kate.desktop '{HOME}/Documents/Exhibition.md'", "libreoffice-writer.desktop"):
        start(vm, command)
    for theme in ("catppuccin-latte", "gruvbox", "adaptive"):
        vm.me(f"nova theme set {theme}", check=False)
        time.sleep(2)
        see(vm, f"four apps in {theme}")
    close_all(vm)

    # A file and a link, as KDE's own apps open them.
    for what, target in (("a picture", f"{HOME}/Pictures/Harbour.png"), ("a text", f"{HOME}/Documents/Exhibition.md"), ("a link", "https://cachyos.org")):
        start(vm, f"kde-open '{target}'")
        see(vm, f"{what} opened from a KDE app")
        close_all(vm)

    vm.key("super+b", 0.6)
    see(vm, "the bar and its tray")
    vm.key("escape")
    vm.text("tray.txt", vm.me(TRAY, check=False))
    vm.text("apps.log", vm.run("cat /tmp/apps.log", check=False))
    vm.well("after the apps")


def flathub(vm):
    ready(vm, "firefox chromium steam lib32-vulkan-virtio flatpak cachy-update cachyos-hello")
    vm.check("nothing of CachyOS's starts that Nova does itself", "\n".join(sorted(theirs(vm)[0])))
    opens(vm, OPENS_ALONE)
    start(vm, f"gio open {HOME}/Videos/Trip.mp4")  # as Files does
    see(vm, "a film")
    said = vm.me("pgrep -a mpv", check=False)
    vm.check("a film opens in mpv, decoded by the graphics card where it can", "" if "--hwdec=auto" in said else said or "no mpv")
    close_all(vm)
    vm.run("/usr/lib/nova/nova-apps-apply setup", 180, check=False)
    vm.run("flatpak install -y --noninteractive --system flathub com.google.Chrome com.discordapp.Discord com.spotify.Client com.visualstudio.code", 900)
    vm.text("flatpak.txt", vm.run("flatpak list; df -h /", check=False))

    # "Make it the default", said to a browser, is what Settings shows.
    vm.me("nova default browser firefox", check=False)
    vm.me("timeout 30 chromium --make-default-browser >>/tmp/apps.log 2>&1", check=False)
    said = vm.me("nova default browser").strip()
    vm.check("Chromium, told to be the default browser, is it", "" if said == "chromium" else said)
    start(vm, "com.google.Chrome.desktop")
    see(vm, "chrome's terms")
    vm.key("enter", 4)
    see(vm, "chrome asks to be the default")
    vm.key("enter", 8)
    see(vm, "chrome for the first time")
    close_all(vm)
    # Flathub's has no xdg-settings in its sandbox to do so with: Settings can.
    vm.me("nova default browser chrome", check=False)
    said = vm.me("LC_ALL=C gio mime x-scheme-handler/https | head -1", check=False)
    vm.check("Flathub's Chrome, chosen in Settings, has the links", "" if "com.google.Chrome.desktop" in said else said)
    vm.me("nova-settings apps")
    time.sleep(2)
    see(vm, "default apps in settings")
    close_all(vm)
    # Opened by another app, and not by Nova's menu, which shows it the theme.
    one(vm, "a link in chrome", "xdg-open https://cachyos.org", "ctrl+o")
    tabs = ["convert", next(vm.shots.glob("*-a-link-in-chrome.png")), "-crop", "1200x30+600+58", "-colorspace", "Gray", "-format", "%[fx:mean]", "info:"]
    light = float(subprocess.run(tabs, capture_output=True, text=True, check=True).stdout)
    vm.check("a link opens a sandboxed browser as dark as the theme", "" if light < 0.3 else f"its row of tabs: {light:.2f} of white")
    start(vm, "com.discordapp.Discord.desktop", 120)
    time.sleep(25)
    see(vm, "discord")
    vm.text("tray.txt", vm.me(TRAY, check=False))
    close_all(vm)
    start(vm, "com.spotify.Client.desktop", 120)
    time.sleep(10)
    see(vm, "spotify")
    close_all(vm)
    one(vm, "vs code", f"com.visualstudio.code.desktop {HOME}/Documents", "ctrl+o", welcome=True)
    start(vm, "steam.desktop", 120)
    for moment in range(6):
        time.sleep(15)
        see(vm, f"steam {moment}")
    close_all(vm)
    see(vm, "the bar and its tray")
    vm.text("apps.log", vm.run("cat /tmp/apps.log", check=False))
    vm.well("after the apps")
