"""What anybody does in the first hour with a new computer, at a CachyOS that
had no desktop: each step is done as a person does it, by what is written on
the screen, and looked at. One that fails does not keep the next from its turn."""
import subprocess
import time

from computer import PASSWORD, USER
from scenes import put
from vm import Failed

HOME = f"/home/{USER}"
NETWORK, SECRET = "Harbour Cafe", "two flat whites"

# A wireless card and, in a network of its own, the router of a café.
ROUTER = f"""
set -e
pacman -S --noconfirm --needed hostapd dnsmasq iw >/dev/null
modprobe mac80211_hwsim radios=2
udevadm settle
card=$(ls -d /sys/class/net/*/phy80211 | tail -1); name=$(basename "$(dirname "$card")"); phy=$(cat "$card/name")
ip netns add cafe
iw phy "$phy" set netns name cafe
printf '%s\\n' interface=$name driver=nl80211 'ssid={NETWORK}' hw_mode=g channel=6 wpa=2 wpa_key_mgmt=WPA-PSK rsn_pairwise=CCMP 'wpa_passphrase={SECRET}' >/run/router.conf
ip netns exec cafe ip link set lo up
ip netns exec cafe ip addr add 10.77.0.1/24 dev $name
ip netns exec cafe hostapd -B /run/router.conf
ip netns exec cafe dnsmasq --interface=$name --dhcp-range=10.77.0.10,10.77.0.90 --no-resolv --address=/#/10.77.0.1
"""

LETTER = """<svg xmlns="http://www.w3.org/2000/svg" width="595" height="842" font-family="Inter" font-size="14">
<text x="60" y="100" font-size="28" font-weight="bold">Boarding pass</text>
<text x="60" y="140">Harbour line, 09:40, pier 4</text><rect x="60" y="180" width="200" height="200" fill="none" stroke="black" stroke-width="4"/></svg>"""

# A video call, as a browser sees one.
CALL = """<!doctype html><meta charset=utf-8><title>Call with Mira</title>
<style>body{font:20px sans-serif;margin:40px}button{font:20px sans-serif;padding:10px 20px}video{width:480px;display:block;margin:20px 0;background:#888}</style>
<h1>Call with Mira</h1><button id=join autofocus>Join the call</button> <button id=share>Present the screen</button><video id=me autoplay muted></video><p id=said>Waiting
<script>
const say = text => said.textContent = text
join.onclick = () => navigator.mediaDevices.getUserMedia({video: true, audio: true}).then(s => { me.srcObject = s; say("Camera on") }, e => say("Refused " + e.name))
share.onclick = () => navigator.mediaDevices.getDisplayMedia({video: true}).then(s => { me.srcObject = s; say("Presenting") }, e => say("Refused " + e.name))
</script>"""

# What websites give: an app for any Linux, ones for Debian and Windows, and
# what Flathub's Install button does.
FOR_DOWNLOAD = {
    "Sketchbook.AppImage": "#!/bin/sh\nexec foot sleep 20\n",
    "Painter.deb": "!<arch>\n",
    "Setup.exe": "MZ",
    "GIMP.flatpakref": "[Flatpak Ref]\nName=org.gimp.GIMP\nBranch=stable\nUrl=https://dl.flathub.org/repo/\n",
}
# One that somebody made, for the older FUSE, as most are.
VAULT = "https://github.com/keepassxreboot/keepassxc/releases/download/2.7.9/KeePassXC-2.7.9-x86_64.AppImage"


def windows(vm):
    """The open windows' classes and titles."""
    return [line.split("\t") for line in vm.me(r"hyprctl -j clients | jq -r '.[] | select(.mapped) | [.class, .title] | @tsv'").splitlines()]


def close_all(vm):
    for _ in range(3):
        vm.key("escape")
    for _ in range(12):
        if not windows(vm):
            return
        vm.press("Close window", 0.4)
    vm.me("hyprctl -j clients | jq -r '.[].pid' | xargs -r kill", check=False)


def opened(vm, what, timeout=20):
    """Until a window has this in its class or title."""
    end = time.time() + timeout
    while not any(what.lower() in " ".join(window).lower() for window in windows(vm)):
        if time.time() > end:
            raise Failed(f"no window of {what} within {timeout} s: {windows(vm)}")
        time.sleep(0.4)


def menu(vm, text, picture=None):
    """Finds something in the menu and takes the first row."""
    vm.press("Nova menu", 0.6)
    vm.type(text)
    time.sleep(0.8)
    if picture:
        vm.shot(picture)
    vm.key("enter", 0.5)


# The steps, in the order a person comes to them

def welcome(vm):
    vm.shot("first sight")
    found = [title for _, title in windows(vm)]
    vm.check("one welcome at a time, Nova's first", "" if found == ["Welcome to Nova"] else f"open: {found}")
    for _ in range(3):
        vm.key("right", 0.2)
    vm.shot("another look picked")
    vm.key("enter", 0.6)
    vm.shot("the keys")
    vm.press("Nova menu", 0.8)
    vm.key("escape", 0.5)
    vm.press("Terminal", 1.5)
    vm.shot("a terminal beside the keys")
    vm.press("Float or tile window", 0.8)
    vm.press("Close window", 0.8)
    vm.shot("the keys tried")
    vm.key("enter", 0.6)
    vm.shot("the last page")
    vm.key("enter", 1.5)
    vm.shot("after the welcome")
    vm.check("the welcome is over", "" if not windows(vm) else str(windows(vm)))


def wifi(vm):
    vm.press("Network panel", 1)
    vm.wait(f"/run/vm/as 'nmcli -g SSID dev wifi' | grep -q '{NETWORK}'", 30, "the café's network to be found")
    vm.shot("networks")
    vm.click_on(NETWORK)
    time.sleep(0.8)
    vm.shot("asked for the password")
    vm.type("one flat white\n")
    time.sleep(12)
    vm.shot("a wrong password for the network")
    vm.key("ctrl+a")
    vm.type(SECRET + "\n")
    vm.wait("nmcli -t -f TYPE,STATE dev | grep -q '^wifi:connected'", 40, "Wi-Fi")
    vm.shot("on the network")
    vm.key("escape")
    vm.shot("the bar with wi-fi")


def browser(vm):
    vm.press("Browser", 1)
    opened(vm, "firefox", 30)
    time.sleep(4)
    vm.shot("the browser for the first time")


def an_app(vm):
    """From the App Center, which is full of apps at its first opening."""
    menu(vm, "app center", "the app center in the menu")
    opened(vm, "App Center")
    time.sleep(3)
    vm.shot("the app center for the first time")
    vm.check("the App Center needs no setting up", "it asks to be set up" if vm.find("Set up") else "")
    # Its search has the focus.
    vm.type("vlc")
    time.sleep(2)
    vm.shot("looking for an app")
    # Another app's button is in the same row, and this one's is not always read.
    x, y = vm.find("VLC media player") or (771, 381)
    get = vm.find("Get", beside="VLC media player")
    vm.click(*(get if get and get[0] < x + 400 else (x + 247, y - 10)))
    time.sleep(2)
    vm.shot("the password for an app")
    if vm.find("Password needed"):  # not within five minutes of the last one
        vm.type(PASSWORD + "\n")
    time.sleep(6)
    vm.shot("an app on its way")
    try:
        vm.wait("pacman -Q vlc && ! pgrep -x pacman", 240, "VLC")
    except Failed as late:
        raise Failed(f"{late}; its job says: " + vm.run("tail -qn 8 /run/user/*/nova/apps/*.log", check=False))
    time.sleep(3)
    vm.shot("an app that arrived")
    close_all(vm)
    menu(vm, "vlc", "the new app in the menu")
    opened(vm, "vlc", 30)
    time.sleep(2)
    vm.shot("the new app open")


def dark(vm):
    menu(vm, "dark mode", "dark mode in the menu")
    time.sleep(2)
    vm.shot("where dark mode is")
    x, y = vm.find("Tokyo Night") or (1217, 565)
    vm.click(x, y - 40)
    time.sleep(3)
    vm.shot("dark")
    vm.check("apps are told it is dark", "" if "dark" in vm.me("gsettings get org.gnome.desktop.interface color-scheme") else "they are not")
    close_all(vm)


def of_the_desktop(vm):
    """The wallpaper there is now."""
    return vm.me("readlink -f ~/.local/state/nova/current/background")


def wallpaper(vm):
    vm.click(500, 700, "right")
    time.sleep(1)
    vm.shot("right click on the desktop")
    x, y = vm.find("Displays") or (600, 760)
    vm.click(x, y)
    time.sleep(2)
    vm.shot("displays from the desktop")
    vm.check("a right click on the desktop leads to its settings", "" if any("settings" in " ".join(window).lower() for window in windows(vm)) else f"open: {windows(vm)}")
    close_all(vm)
    vm.click(1910, 1190, "right")
    time.sleep(0.8)
    vm.shot("right click in the corner")
    vm.key("down")
    vm.key("enter", 1.5)
    vm.shot("the wallpapers from the desktop")
    vm.key("escape", 0.6)
    menu(vm, "wallpaper", "wallpaper in the menu")
    time.sleep(1.5)
    vm.shot("the wallpapers")
    was = of_the_desktop(vm)
    vm.click(1475, 620)  # the picture beside the one there is now
    time.sleep(1)
    vm.shot("another wallpaper chosen")
    vm.click(960, 550)
    time.sleep(3)
    vm.shot("another wallpaper")
    vm.check("two clicks in the picker change the wallpaper", "" if (now := of_the_desktop(vm)) != was else f"it is still {was}")
    menu(vm, "appearance")
    time.sleep(2)
    x, y = vm.find("WALLPAPER") or (785, 633)
    vm.click(x + 354, y + 60)
    time.sleep(3)
    vm.shot("a wallpaper from settings")
    vm.check("a click in Settings changes the wallpaper", "" if of_the_desktop(vm) not in (was, now) else f"it is still {now}")
    close_all(vm)


def files(vm):
    vm.press("Files", 3)
    vm.shot("files")
    vm.click_on("Pictures")
    vm.key("enter", 1.5)
    vm.shot("pictures in files")
    vm.click_on("Harbour.jpg", button="right")
    time.sleep(1)
    vm.shot("right click on a picture")
    vm.click_on("Set as Background")
    time.sleep(1.5)
    vm.shot("files asks for the background")
    # The button, by the card's title: words in a button are not always read.
    x, y = vm.find("Set as wallpaper") or (894, 544)
    vm.click(x + 182, y + 108)
    time.sleep(3)
    vm.shot("a picture of one's own in the background")
    vm.check("a picture can be made the background in Files", "" if "arbour" in (now := of_the_desktop(vm)) else f"it is {now}")
    menu(vm, "boarding", "a file found in the menu")
    time.sleep(4)
    vm.shot("a pdf opened")
    vm.check("a PDF opens in something", "" if any("Boarding" in title for _, title in windows(vm)) else f"open: {windows(vm)}; for PDFs: " + vm.me("gio mime application/pdf", check=False))
    close_all(vm)
    menu(vm, "harbour.jpg")
    time.sleep(4)
    vm.shot("a picture opened")


def downloads(vm):
    """What a website gives somebody who asks it for an app: one for any Linux,
    one for Debian and one for Windows."""
    vm.press("Files", 3)
    vm.shot("the home folder")
    there = set(vm.run(f"ls {HOME}").splitlines())
    vm.check("the home has its folders", "" if {"Desktop", "Documents", "Downloads", "Music", "Pictures", "Videos"} <= there else f"only {sorted(there)}")
    beside = vm.me("cat ~/.config/gtk-3.0/bookmarks", check=False)
    vm.check("Files has Downloads and Documents at its side", "" if "/Downloads" in beside and "/Documents" in beside else f"its bookmarks: {beside!r}")
    vm.click_on("Downloads")
    vm.key("enter", 1.5)

    def asks(name, words):
        vm.click_on(name)
        vm.key("enter", 2)
        vm.shot(f"{name} opened")
        vm.check(f"{name}: Nova's card says {words!r}", "" if vm.find(words) else "it is not on the screen")

    there = lambda path: vm.ok(f"test -x {HOME}/{path}")
    asks("Sketchbook.AppImage", "comes from the web")
    vm.key("enter", 1.5)  # on Cancel
    vm.check("nothing runs without a yes", "" if not there("Downloads/Sketchbook.AppImage") and len(windows(vm)) == 1 else str(windows(vm)))
    vm.key("enter", 1.5)
    vm.key("right", 0.3)
    vm.shot("about to open it")
    vm.key("enter", 3)
    vm.shot("the app from a website")
    vm.check("an AppImage runs, and is kept in Applications", "" if there("Applications/Sketchbook.AppImage") and len(windows(vm)) == 2 else str(windows(vm)))
    vm.check("and comes up with the keys", "" if "foot" in vm.me("hyprctl -j activewindow | jq -r .class") else vm.me("hyprctl activewindow"))
    vm.press("Close window", 1)

    asks("KeePassXC.AppImage", "comes from the web")
    vm.key("right", 0.3)
    vm.key("enter")
    opened(vm, "keepassxc", 40)
    time.sleep(3)
    vm.shot("a real app from a website")
    close_all(vm)
    vm.press("Nova menu", 0.6)
    vm.type("keepass")
    time.sleep(0.8)
    vm.shot("it is in the menu")
    vm.key("enter")
    opened(vm, "keepassxc", 20)
    vm.check("it opens from the menu, with its own icon", "" if vm.ok(f"grep -q '^Icon=/' {HOME}/.local/share/applications/appimage-KeePassXC*.desktop") else vm.run(f"cat {HOME}/.local/share/applications/appimage-*", check=False))
    close_all(vm)
    vm.press("Nova menu", 0.6)
    vm.type("keepass")
    time.sleep(0.8)
    vm.key("delete", 1)
    vm.shot("taking it away again")
    vm.key("enter", 2.5)
    vm.shot("taken away")
    vm.check("an AppImage taken out of the menu is in the trash", vm.run(f"ls {HOME}/Applications | grep KeePass", check=False))

    for name, words in (("Painter.deb", "is for Debian"), ("Setup.exe", "for Windows"), ("GIMP.flatpakref", "")):
        vm.press("Files", 2.5)
        vm.click_on("Downloads")
        vm.key("enter", 1.5)
        if words:
            asks(name, words)
        else:
            vm.click_on(name)
        vm.key("enter", 3)
        vm.shot(f"where {name} leads")
        vm.check(f"{name} leads to the App Center", "" if any("App Center" in title for _, title in windows(vm)) else f"open: {windows(vm)}")
        close_all(vm)


def copy_and_paste(vm):
    """From a text into a terminal, and a picture of the screen."""
    menu(vm, "packing list")
    time.sleep(4)
    vm.shot("a text opened")
    vm.key("ctrl+a", 0.3)
    vm.press("Copy", 0.5)
    vm.press("Terminal", 2)
    vm.type("tee pasted.txt\n")  # the same keys on every keyboard
    vm.press("Paste", 0.8)
    vm.key("enter")
    vm.key("ctrl+d", 0.5)
    vm.shot("copied into a terminal")
    vm.check("what was copied arrives", "" if "sun cream" in vm.run(f"cat {HOME}/pasted.txt", check=False) else "pasted.txt has not the words")
    close_all(vm)
    vm.press("Screenshot", 1.2)
    vm.shot("picking what to take")
    vm.drag(400, 300, 1000, 700)
    time.sleep(2)
    vm.shot("a part of the screen taken")
    vm.check("the screenshot can be pasted", "" if "image/png" in vm.me("wl-paste -l", check=False) else vm.me("wl-paste -l", check=False) or "nothing is copied")


def stuck(vm):
    """What hands from Windows press when something hangs."""
    vm.press("Terminal", 2)
    vm.key("ctrl+alt+delete", 1)
    vm.shot("ctrl, alt and delete")
    vm.check("Ctrl+Alt+Delete closes nothing", "" if windows(vm) else "the terminal is gone")
    close_all(vm)


def second_screen(vm):
    vm.press("Terminal", 2)
    vm.plug_screen(1920, 1080)
    time.sleep(6)
    vm.shot("a second screen plugged in")
    vm.shot("the second screen", screen=1)
    vm.me("nova-settings displays", check=False)
    time.sleep(2)
    vm.shot("settings with two screens")
    vm.check("the second screen is used", "" if vm.me("hyprctl -j monitors | jq length").strip() == "2" else vm.me("hyprctl monitors all"))
    vm.unplug_screen()
    time.sleep(5)
    vm.shot("the second screen unplugged")
    vm.check("its windows are still there", "" if len(windows(vm)) == 2 else str(windows(vm)))
    close_all(vm)


def stick(vm):
    vm.plug_stick("HOLIDAY")
    time.sleep(5)
    vm.shot("a usb stick plugged in")
    vm.check("the stick is mounted", "" if vm.ok("findmnt -rno TARGET | grep HOLIDAY") else vm.run("lsblk -f"))
    vm.press("Files", 3)
    vm.shot("the stick in files")
    vm.click_on("HOLIDAY")
    time.sleep(1.5)
    vm.shot("what is on the stick")
    vm.unplug_stick()
    time.sleep(3)
    vm.shot("the stick pulled out")
    close_all(vm)


def printer(vm):
    menu(vm, "printer", "printer in the menu")
    time.sleep(2)
    vm.shot("printers")
    close_all(vm)


def call(vm):
    vm.run("modprobe vivid n_devs=1 node_types=0x1")
    vm.run(f"systemd-run --quiet --uid={USER} --unit=call python3 -m http.server 8000 --bind 127.0.0.1 --directory {HOME}/call")
    vm.me("nova-launch-browser http://localhost:8000/", check=False)
    opened(vm, "Call with Mira", 40)
    time.sleep(2)
    vm.key("enter", 3)
    vm.shot("the browser asks for the camera")
    vm.key("alt+a")  # the underlined letter of "Allow"
    time.sleep(4)
    vm.shot("in a call")
    vm.key("tab")  # to "Present the screen"
    vm.key("enter", 3)
    vm.shot("the browser asks for the screen")
    vm.key("alt+a", 4)
    vm.shot("what to present")
    vm.key("down")  # picks the first row, which Enter then shares
    vm.key("enter", 3)
    vm.shot("presenting")
    close_all(vm)


def no_bluetooth(vm):
    vm.press("Bluetooth panel", 1.5)
    vm.shot("bluetooth where there is none")
    vm.key("escape")


def update(vm):
    """One package as if it were older, so that there is something to update."""
    vm.run("""cd /var/lib/pacman/local; old=$(pacman -Q nano 2>/dev/null || { pacman -S --noconfirm nano >/dev/null; pacman -Q nano; }); old=${old#* }
      mv "nano-$old" nano-1.0-1; sed -i "/^%VERSION%/{n;s/.*/1.0-1/}" nano-1.0-1/desc""")
    menu(vm, "software update", "update in the menu")
    time.sleep(15)
    vm.shot("an update is there")
    vm.check("updates can be looked for", vm.me("nova-update-check --json 2>&1 >/dev/null; jq -r '.error // empty' ~/.local/state/nova/updates.json", timeout=240, check=False))
    # The button, by the page's title, whose words are in the list at the side too.
    x, y = vm.find("Software update") or (845, 290)
    vm.click(1321, (y if x > 700 else 290) + 62)
    time.sleep(3)
    vm.shot("the update asks")
    vm.type(PASSWORD + "\n")
    vm.wait("! pacman -Q nano | grep -q 1.0-1 && ! pgrep -x pacman", 180, "the update")
    time.sleep(4)
    vm.shot("updated")
    close_all(vm)


STEPS = [welcome, wifi, browser, an_app, dark, wallpaper, files, downloads, copy_and_paste, stuck, second_screen, stick, printer, call, no_bluetooth, update]


def stage(vm):
    """The router, and what a person brings along."""
    vm.run(ROUTER, 120)
    put(vm, "Documents/Packing list.txt", "passport\nsun cream\nthe good camera\n")
    put(vm, "call/index.html", CALL)
    for name, content in FOR_DOWNLOAD.items():
        put(vm, f"Downloads/{name}", content)
    vm.run(f"curl -fsSL -o {HOME}/Downloads/KeePassXC.AppImage {VAULT}", 300)
    put(vm, "boarding.svg", LETTER)
    vm.run(f"cd {HOME} && mkdir -p Documents Pictures && rsvg-convert -f pdf -o 'Documents/Boarding pass.pdf' boarding.svg && rm boarding.svg")
    subprocess.run(["convert", "-size", "1600x1000", "gradient:#f6a65a-#2b4a7a", "-fill", "#1b2b45", "-draw", "rectangle 0,700 1600,1000", vm.share / "harbour.jpg"], check=True)
    vm.run(f"cp /run/vm/harbour.jpg {HOME}/Pictures/Harbour.jpg; chown -R {USER}:{USER} {HOME}")


def first_hour(vm):
    vm.install(picture=False)
    vm.reboot()
    vm.wait("curl -sfo /dev/null https://cachyos.org", 60, "a network")
    stage(vm)
    vm.cable(False)
    vm.log_in(picture="login screen")
    hour(vm)


def hour(vm):
    """The steps, from the first login on, with the cable out."""
    for step in STEPS:
        name = step.__name__.replace("_", " ")
        try:
            step(vm)
        except Exception as error:
            vm.shot(f"{name} stopped here", still=False)
            vm.check(f"{name}: a person gets through", f"{type(error).__name__}: {error}")
        close_all(vm)
        if step is wifi:
            # The café is left: its router has one address for every name.
            vm.run("pkill hostapd")
            vm.cable(True)
            vm.wait("curl -sfo /dev/null https://cachyos.org", 60, "a network")
        vm.well(f"after {name}")
