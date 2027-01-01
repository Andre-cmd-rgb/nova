"""Odd screens, and odd places to live: what no other test's computer has.

screens   a second screen beside one at 1.25, taken away with each thing open on
          it and under the lock, stood upright, and a small old laptop's size
places    a German keyboard known to X11's file alone, no network and no sound at
          the first login, a home with a space and an apostrophe on another disk,
          fish, and no sudo; then Arabic with 12 hours, a French keyboard and zsh
"""
import json
import re
import subprocess
import time

import computer
from computer import PASSWORD, USER
from scenes import put
from vm import Failed

ODD_HOME = "/data/Sam's home"
# Of Hyprland's own, as a screen goes, and as a runner is slow.
computer.HYPRLAND_NOISE = re.compile(computer.HYPRLAND_NOISE.pattern + "|Cannot commit|No CRTC|event processing lagging|log rate limit")
LAYERS = {"the menu": "nova-menu", "emoji": "nova-emojis", "the themes": "nova-image-picker"}
SHELL = "pgrep -o -u 1000 -x quickshell"


def displays(vm):
    return json.loads(vm.me("hyprctl -j monitors"))


def until(what, holds, timeout=20):
    end = time.time() + timeout
    while not holds():
        if time.time() > end:
            raise Failed(f"not within {timeout} s: {what}")
        time.sleep(0.3)


def plug(vm, width, height):
    before = {display["name"] for display in displays(vm)}
    vm.plug_screen(width, height)
    until(f"a screen of {width}x{height}", lambda: {display["name"] for display in displays(vm)} > before)
    vm.still(8)


def unplug(vm):
    vm.unplug_screen()
    until("one screen left", lambda: len(displays(vm)) == 1)
    time.sleep(0.7)


def focus(vm, name):
    vm.me(f"hyprctl dispatch 'hl.dsp.focus({{ monitor = \"{name}\" }})'")


def in_sight(vm, what):
    """Where the keys go: a window one sees, if there is any."""
    window = json.loads(vm.me("hyprctl -j activewindow"))
    shown = {display["activeWorkspace"]["id"] for display in displays(vm)}
    vm.check(f"{what}: the keys go to a window in sight", "" if window.get("workspace", {}).get("id") in shown else f"they go to {window.get('title')!r} on {window.get('workspace')}, with {shown} shown")


def layer(vm, name):
    return f'"{name}"' in vm.me("hyprctl -j layers")


def kept(vm, *change):
    vm.me("nova monitor set " + " ".join(change) + " && nova monitor keep")
    vm.still(8)


def snap(vm, name, screen=0):
    """Soon: a caret that blinks is waited for no longer."""
    vm.shot(name, timeout=4, screen=screen)


def both(vm, name):
    snap(vm, name)
    snap(vm, name + " second", 1)


def alive(vm, what, before):
    """The same shell, which answers, and says nothing of its own code."""
    said = vm.me("nova-shell shell ping", check=False).strip()
    now = vm.run(SHELL, check=False).strip()
    vm.check(f"{what}: the shell carries on", "" if (said, now) == ("ok", before) else f"it says {said!r}, and is process {now}, not {before}")


def question(vm, command="true"):
    """Asked from the desktop, as an app is: pkexec asks nothing for one whose parent is gone."""
    vm.me(f"""hyprctl dispatch 'hl.dsp.exec_cmd("pkexec {command} >/tmp/pkexec.txt 2>&1; echo ended with $? >>/tmp/pkexec.txt")'; sleep 1.5""")


OPEN = {
    "the menu": lambda vm: vm.press("Nova menu", 0.8), "the sound panel": lambda vm: vm.press("Sound panel", 0.8),
    "the month": lambda vm: vm.press("Calendar", 0.8), "emoji": lambda vm: vm.press("Emoji", 0.8),
    "the themes": lambda vm: vm.press("Theme picker", 1.5), "settings": lambda vm: vm.me("nova-settings displays"),
    "a screenshot": lambda vm: vm.press("Screenshot", 1), "a question": lambda vm: question(vm),
    "a notification": lambda vm: vm.me("notify-send -a Files 'The copy is done' '24 photos are in Pictures'"),
}


def screens(vm):
    vm.install(picture=False)
    vm.reboot()
    vm.log_in()
    vm.me("mkdir -p ~/.local/state/nova; touch ~/.local/state/nova/welcomed; nova-shell shell hide nova.welcome", check=False)
    first = displays(vm)[0]["name"]
    vm.press("Terminal", 2)
    plug(vm, 2560, 1440)
    kept(vm, first, "scale", "1.25")
    second = next(display["name"] for display in displays(vm) if display["name"] != first)
    focus(vm, second)
    vm.press("Terminal", 2)
    both(vm, "two screens")
    vm.text("two screens.json", json.dumps(displays(vm), indent=1))
    was = vm.run(SHELL).strip()

    for name, open_it in OPEN.items():
        focus(vm, second)
        open_it(vm)
        if name in LAYERS:
            until(f"{name} on the second", lambda: layer(vm, LAYERS[name]))
        time.sleep(0.7)
        snap(vm, f"{name} on the second", 1)
        unplug(vm)
        snap(vm, f"{name} its screen gone")
        alive(vm, f"{name}, its screen gone", was)
        if name != "a question":
            in_sight(vm, f"{name}, its screen gone")
        if name in LAYERS:
            open_it(vm)
            time.sleep(0.7)
            vm.check(f"{name} opens at the first press then", "" if layer(vm, LAYERS[name]) else "it does not")
            snap(vm, f"{name} again")
        vm.key("escape", 0.3)
        vm.key("escape", 0.3)
        if name == "settings":
            vm.me("hyprctl -j clients | jq -r '.[] | select(.title | test(\"Settings|Displays\")) | .address' | xargs -rI{} hyprctl dispatch 'hl.dsp.window.close({ window = \"address:{}\" })'", check=False)
        snap(vm, f"{name} put away")
        plug(vm, 2560, 1440)
        was = vm.run(SHELL).strip()
    where = vm.me("hyprctl -j clients | jq -r '.[] | \"\\(.class) \\(.monitor) \\(.workspace.id)\"'")
    vm.check("a terminal is back on each screen", "" if len({line.split()[1] for line in where.splitlines()}) == 2 else where)
    vm.well("screens that come and go")

    # Locked, and a screen that goes and comes.
    focus(vm, second)
    vm.press("Lock screen")
    vm.wait("test \"$(/run/vm/as nova-shell lock state)\" = secure", 10, "the lock")
    both(vm, "locked on two")
    vm.type(PASSWORD[:3])
    unplug(vm)
    snap(vm, "locked, one gone")
    vm.check("it stays locked as a screen goes", "" if vm.me("nova-shell lock state").strip() == "secure" else "it opened")
    vm.type(PASSWORD[3:5])
    plug(vm, 2560, 1440)
    both(vm, "locked, and back")
    vm.type(PASSWORD[5:] + "\n")
    vm.wait("test \"$(/run/vm/as nova-shell lock state)\" = unlocked", 15, "the password typed across it to open the lock")
    both(vm, "unlocked on two")
    alive(vm, "the lock over a screen that goes", was)

    # Upright, and the other way round.
    kept(vm, second, "rotate", "90")
    focus(vm, second)
    snap(vm, "upright", 1)
    for name in ("the menu", "the month", "the themes", "settings", "a screenshot", "a notification"):
        focus(vm, second)
        OPEN[name](vm)
        time.sleep(0.7)
        snap(vm, f"upright {name}", 1)
        vm.key("escape", 0.3)
        vm.key("escape", 0.5)
        if name == "settings":
            vm.press("Close window", 0.8)
    vm.press("Lock screen")
    vm.wait("test \"$(/run/vm/as nova-shell lock state)\" = secure", 10, "the lock")
    snap(vm, "upright lock", 1)
    vm.type(PASSWORD + "\n")
    vm.wait("test \"$(/run/vm/as nova-shell lock state)\" = unlocked", 15, "the lock to open")
    vm.well("an upright screen")
    unplug(vm)

    # An old laptop's, as the only other screen, and the login on two.
    vm.me("rm -f ~/.local/state/nova/toggles/hypr/display-settings.lua; hyprctl reload")
    plug(vm, 1366, 768)
    focus(vm, second)
    vm.me("nova-settings keyboard")
    snap(vm, "settings on a small screen", 1)
    for name in ("the menu", "the month", "the sound panel"):
        focus(vm, second)
        OPEN[name](vm)
        snap(vm, f"small {name}", 1)
        vm.key("escape", 0.3)
        vm.key("escape", 0.3)
    vm.well("a small screen")
    vm.log_out()
    both(vm, "login on two")
    vm.text("login screens.json", vm.run("export XDG_RUNTIME_DIR=/run/user/$(id -u greeter); hyprctl -i 0 -j monitors", check=False))
    vm.log_in()
    both(vm, "logged in on two")
    vm.well("logged in on two screens")


def places(vm):
    vm.install(picture=False)
    vm.run(f"""set -e
    truncate -s 3G /data.img; mkfs.ext4 -q /data.img; mkdir -p /data; echo '/data.img /data ext4 loop 0 0' >>/etc/fstab; mount /data
    loginctl terminate-user {USER} || true; sleep 2; pkill -KILL -u {USER} || true; sleep 1
    usermod -d "{ODD_HOME}" -m {USER}
    gpasswd -d {USER} wheel
    command -v fish >/dev/null || pacman -S --noconfirm fish; command -v zsh >/dev/null || pacman -S --noconfirm zsh
    usermod -s /usr/bin/fish {USER}
    grep -rl '^{USER} ' /etc/sudoers.d | xargs -r rm
    sed -i 's/^#\\(de_DE.UTF-8\\|ar_EG.UTF-8\\|fr_FR.UTF-8\\)/\\1/' /etc/locale.gen; locale-gen >/dev/null
    printf 'LANG=de_DE.UTF-8\\n' >/etc/locale.conf
    printf 'KEYMAP=de\\n' >/etc/vconsole.conf
    install -d /etc/X11/xorg.conf.d
    printf 'Section "InputClass"\\n    Identifier "system-keyboard"\\n    MatchIsKeyboard "on"\\n    Option "XkbLayout" "de"\\nEndSection\\n' >/etc/X11/xorg.conf.d/00-keyboard.conf
    printf 'blacklist snd_hda_intel\\n' >/etc/modprobe.d/vm-no-sound.conf
    """, 180)
    vm.text("before.txt", vm.run("cat /etc/vconsole.conf /etc/locale.conf; id sam; getent passwd sam; ls -la /data \"/data/Sam's home\"", check=False))
    vm.cable(False)
    vm.reboot()
    vm.log_in(picture="login with no network")
    snap(vm, "the first login")
    vm.well("a first login with no network")
    vm.check("the keys are German", "" if "German" in vm.me("hyprctl -j devices | jq -r '.keyboards[].active_keymap'") else vm.me("hyprctl -j devices"))
    vm.check("PATH and the rest are there under fish", "" if "/usr/lib/nova/bin" in vm.me("echo $PATH") else vm.me("env"))
    vm.key("enter", 0.5); vm.key("enter", 0.5); vm.key("enter", 0.5); vm.key("enter", 0.8)
    snap(vm, "past the welcome")
    vm.me("nova-shell shell hide nova.welcome", check=False)
    for name in ("Nova menu", "Network panel", "Sound panel", "Bluetooth panel", "Power panel", "Calendar", "Weather", "Emoji"):
        vm.press(name, 1)
        snap(vm, name)
        vm.key("escape", 0.2); vm.key("escape", 0.2); vm.key("escape", 0.3)
    vm.press("Terminal", 2.5)
    vm.type("pwd\n")
    snap(vm, "a terminal in fish")
    vm.press("Screenshot", 1)
    vm.click(960, 600)
    time.sleep(3)
    vm.check("a screenshot lands in the home", "" if vm.ok(f"find \"{ODD_HOME}\" -name '*.png' -newer /etc/hostname | grep -i screenshot") else vm.run(f"find \"{ODD_HOME}\" -not -path '*/.cache/*' -name '*.png'"))
    snap(vm, "a screenshot in an odd home")
    vm.press("Close window", 1)
    for page in ("network", "sound", "keyboard", "language", "date-time", "updates", "privacy", "lock", "about", "get-dictation", "printers", "displays"):
        vm.me(f"nova-settings {page}", check=False)
        time.sleep(0.8)
        snap(vm, f"settings {page}")
    vm.press("Close window", 1)
    vm.me("nova-shell shell summon nova.store '{}'", check=False)
    time.sleep(4)
    snap(vm, "the app center with no network")
    vm.press("Close window", 1)
    vm.me("nova theme set gruvbox", check=False)
    vm.check("a theme is set in an odd home", "" if vm.status == 0 else f"it ended with {vm.status}")
    snap(vm, "another theme")
    question(vm)
    vm.check("the question comes for one who may not", "" if layer(vm, "nova-polkit") else "no card")
    snap(vm, "a question to one who may not")
    vm.key("escape", 0.5)
    vm.text("doctor.txt", vm.me("nova doctor", check=False))
    vm.well("an odd home")
    vm.press("Lock screen")
    vm.wait("test \"$(/run/vm/as nova-shell lock state)\" = secure", 10, "the lock")
    snap(vm, "locked in German")
    vm.type(PASSWORD + "\n")
    vm.wait("test \"$(/run/vm/as nova-shell lock state)\" = unlocked", 15, "the lock to open")

    # The network comes while somebody is there.
    vm.cable(True)
    time.sleep(8)
    snap(vm, "the network is back")
    vm.text("weather.txt", vm.me("curl -sS -m 8 'https://api.open-meteo.com/v1/forecast?latitude=51.5&longitude=-0.1&current=temperature_2m'; curl -sS -m 5 -o /dev/null -w '%{http_code}' https://archlinux.org; fc-match emoji; fc-match ':charset=1fae9'; pacman -Q | grep -i 'emoji\\|^noto'", check=False))
    vm.press("Weather", 3)
    snap(vm, "the weather with a network")
    vm.key("escape", 0.5)

    # Somebody else's habits.
    vm.run(f"usermod -s /usr/bin/zsh {USER}; printf 'LANG=ar_EG.UTF-8\\n' >/etc/locale.conf")
    vm.run("printf 'KEYMAP=fr\\nXKBLAYOUT=us,fr\\nXKBVARIANT=,\\nXKBOPTIONS=grp:alt_shift_toggle\\n' >/etc/vconsole.conf")
    vm.me("nova-bar set nova.clock hours 12 --json && nova-bar set nova.clock format 'dddd h:mm AP'")
    put_odd(vm, "رسالة إلى المطبعة.txt", "مرحبا")
    vm.log_out()
    snap(vm, "login with two layouts")
    vm.log_in()
    snap(vm, "Arabic")
    vm.key("alt+shift", 0.6)
    snap(vm, "the other layout")
    vm.check("alt+shift goes to French", "" if "French" in vm.me("hyprctl -j devices | jq -r '.keyboards[].active_keymap'") else vm.me("hyprctl -j devices | jq -c '.keyboards[] | [.name, .active_keymap]'"))
    vm.key("super+3", 0.6)
    vm.check("Super+3 goes to the third workspace in French", "" if vm.me("hyprctl -j activeworkspace | jq .id").strip() == "3" else vm.me("hyprctl -j activeworkspace"))
    for name in ("Nova menu", "Calendar", "Weather"):
        vm.press(name, 1.2)
        snap(vm, "Arabic " + name)
        vm.key("escape", 0.2); vm.key("escape", 0.3)
    vm.me("notify-send -a رسائل 'لينا منصور' 'هل ما زلنا على الموعد؟ المقهى عند الزاوية فيه طاولة الساعة 12:30، والطاولة بجانب النافذة فارغة.'")
    snap(vm, "Arabic notification")
    for page in ("language", "date-time", "battery", "updates"):
        vm.me(f"nova-settings {page}", check=False)
        time.sleep(0.8)
        snap(vm, f"Arabic settings {page}")
    vm.press("Close window", 1)
    vm.me("nova-calendar week", check=False)
    time.sleep(1.5)
    snap(vm, "Arabic week")
    vm.press("Close window", 1)
    vm.press("Lock screen")
    vm.wait("test \"$(/run/vm/as nova-shell lock state)\" = secure", 10, "the lock")
    snap(vm, "Arabic lock")
    vm.type(PASSWORD + "\n")
    vm.wait("test \"$(/run/vm/as nova-shell lock state)\" = unlocked", 15, "the lock to open in the first layout")
    vm.well("somebody else's habits")


def put_odd(vm, name, content):
    (vm.share / "put").write_text(content)
    vm.run(f"install -D -o {USER} -g {USER} -m 644 /run/vm/put \"{ODD_HOME}/{name}\"")


def more(vm):
    """A screen that comes and goes at the login, three of them, and a question on the one that goes."""
    vm.install(picture=False)
    vm.reboot()
    vm.wait("pgrep -x quickshell", 60, "the login screen")
    vm.still(20)
    vm.plug_screen(2560, 1440)
    time.sleep(3)
    both(vm, "login, a second screen comes")
    vm.type(PASSWORD[:3])
    both(vm, "login, half typed")
    vm.unplug_screen()
    time.sleep(2)
    vm.type(PASSWORD[3:4])
    time.sleep(0.5)
    snap(vm, "login, the second screen goes")
    vm.mark()
    vm.type(PASSWORD[4:] + "\n")
    vm.wait(f"pgrep -u {USER} -x quickshell", 60, "the session, the password typed across it")
    vm.wait("test \"$(/run/vm/as nova-shell shell ping)\" = ok", 30, "Nova's shell")
    vm.still(20)
    vm.me("mkdir -p ~/.local/state/nova; touch ~/.local/state/nova/welcomed; nova-shell shell hide nova.welcome", check=False)
    vm.well("logged in")
    vm.press("Emoji", 1.5)
    snap(vm, "emoji")
    vm.key("escape", 0.3)
    vm.key("escape", 0.3)

    first = displays(vm)[0]["name"]
    kept(vm, first, "scale", "1.25")
    vm.press("Terminal", 2)
    plug(vm, 2560, 1440)
    second = next(display["name"] for display in displays(vm) if display["name"] != first)
    was = vm.run(SHELL).strip()
    focus(vm, second)
    question(vm, "touch /root/asked")
    vm.check("the question comes", "" if layer(vm, "nova-polkit") else "no card: " + vm.run("cat /tmp/pkexec.txt", check=False))
    both(vm, "a question on the second")
    vm.type(PASSWORD[:3])
    unplug(vm)
    time.sleep(0.5)
    snap(vm, "a question, its screen gone")
    asked = layer(vm, "nova-polkit")
    vm.text("question.txt", f"still asked: {asked}\n" + vm.run("pgrep -a pkexec", check=False))
    alive(vm, "a question, its screen gone", was)
    if asked:
        vm.type(PASSWORD[3:] + "\n")
        time.sleep(3)
        vm.check("the password typed across it is taken", "" if vm.ok("test -e /root/asked") else "nothing ran")
    snap(vm, "a question answered")
    vm.key("escape", 0.5)
    question(vm, "touch /root/again")
    vm.check("the next question comes at once", "" if layer(vm, "nova-polkit") else "no card")
    snap(vm, "the next question")
    vm.type(PASSWORD + "\n")
    time.sleep(3)
    vm.check("the next question is answered", "" if vm.ok("test -e /root/again") else vm.run("cat /tmp/pkexec.txt", check=False))
    vm.run(f"gpasswd -d {USER} wheel; grep -rl '^{USER} ' /etc/sudoers.d | xargs -r rm")
    question(vm)
    snap(vm, "a question to one who may not")
    vm.check("the question comes for one who may not", "" if layer(vm, "nova-polkit") else vm.run("cat /tmp/pkexec.txt", check=False))
    vm.key("escape", 1)

    # Three, the third one drawn by Hyprland alone.
    plug(vm, 2560, 1440)
    vm.me("hyprctl output create headless third")
    until("three screens", lambda: len(displays(vm)) == 3)
    vm.still(8)
    vm.text("third.txt", vm.me("nova monitor set third scale 1.5; nova monitor keep; nova monitor set third rotate 90; nova monitor keep; nova monitor", check=False))
    vm.still(8)
    vm.text("three screens.json", json.dumps(displays(vm), indent=1))
    third = lambda name: (vm.run(f"/run/vm/as 'grim -o third /tmp/third.png'; cp /tmp/third.png /run/vm/third.png"), snap(vm, name), snap(vm, name + " second", 1),
                          subprocess.run(["cp", vm.share / "third.png", vm.shots / (name.replace(" ", "-") + "-third.png")]))
    focus(vm, "third")
    vm.press("Terminal", 2)
    third("three screens")
    vm.press("Nova menu", 1)
    third("the menu on the third")
    vm.key("escape", 0.4)
    focus(vm, first)
    vm.me("nova-settings displays")
    vm.still(8)
    snap(vm, "settings with three screens")
    vm.press("Close window", 1)
    focus(vm, "third")
    vm.press("Nova menu", 1)
    vm.me("hyprctl output remove third")
    until("two screens", lambda: len(displays(vm)) == 2)
    time.sleep(1)
    in_sight(vm, "the third gone")
    alive(vm, "the menu, the third gone", vm.run(SHELL).strip())
    both(vm, "the third gone")
    vm.press("Nova menu", 1)
    vm.check("the menu opens at the first press then", "" if layer(vm, "nova-menu") else "it does not")
    both(vm, "the menu, the third gone")
    vm.key("escape", 0.4)
    vm.well("three screens")
