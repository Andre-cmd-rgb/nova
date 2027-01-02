"""An empty computer, all the way: CachyOS's stick, its installer with no
desktop, Nova, the first start. Once with Nova put on from the stick, and on
through the first hour; once from the text login that CachyOS starts with."""
import importlib.machinery
import importlib.util
import json
import pathlib
import re
import subprocess
import tempfile
import time

from computer import PASSWORD, USER, Failed
from first_hour import close_all, hour, menu, opened, stage
from login import GREETER, film

DISK = "violet"  # the encrypted disk's own password

# CachyOS's own, which a person finds in the menu, if they look for it.
HELLO = "pgrep -x cachyos-hello"


def maker():
    """ci/vm/base, which has the ISO and the installer's settings."""
    loader = importlib.machinery.SourceFileLoader("base", str(pathlib.Path(__file__).with_name("base")))
    module = importlib.util.module_from_spec(importlib.util.spec_from_loader("base", loader))
    loader.exec_module(module)
    return module


def told(vm, name):
    """What the installation took."""
    log = vm.run("cat /var/log/nova-install.log")
    vm.text(f"install-{name}.log", log)
    vm.text(f"packages-{name}.txt", vm.run("pacman -Qe; echo; pacman -Qi | awk -F' *: ' '/^Name/ { n = $2 } /^Installed Size/ { print $2, n }' | sort -rh | head -40"))
    print(f"{name}: downloaded", re.findall(r"Total Download Size: +(.*)", log), flush=True)


def first_start(vm, name):
    """The login screen, the first login, and what is on the screen then."""
    vm.log_in(picture="login screen")
    time.sleep(6)
    vm.shot("the first desktop")
    vm.check("one welcome, Nova's", "CachyOS Hello is there too" if vm.ok(HELLO) else "")
    vm.check("the App Center needs no setting up", vm.me("nova-apps-installed | jq -r '.missing[]'"))
    vm.check("nova doctor finds nothing wrong", vm.me("nova doctor --json | jq -r '.problems[] | \"\\(.title): \\(.detail)\"'", check=False))
    vm.well("at the first login")
    vm.text(f"start-{name}.txt", vm.run("systemd-analyze; systemd-analyze critical-chain nova-login.service; systemd-analyze blame | head -30", check=False))


def power_on(vm, when):
    """From the button to the login screen, with the disk's password on the way, wrong at first."""
    vm.start()
    begun = time.time()
    film(vm, f"power on {when}", 20, wide=1920)  # a key pressed in the boot menu would stop it there
    vm.type("wrong\n")
    time.sleep(8)
    vm.key("caps_lock")
    vm.shot("a wrong password for the disk", still=False)
    vm.key("caps_lock")
    for _ in range(10):
        vm.shot("the disk's password", still=False)
        vm.type(DISK + "\n")
        try:
            vm.booted(10)
            break
        except Failed as error:
            last = error
    else:
        raise last
    vm.wait(GREETER, 60, "the login screen")
    print(f"from power on to the login screen: {time.time() - begun:.0f} s", flush=True)


def stick(vm):
    """CachyOS's stick, its installer, and the one command before the restart;
    then the first hour, on that very disk, and the next morning."""
    base = maker()
    vm.pull_the_plug()
    work = pathlib.Path(tempfile.mkdtemp())  # not among the pictures, which are kept
    subprocess.run(["qemu-img", "create", "-q", "-f", "qcow2", vm.disk, "32G"], check=True)
    vm.iso, vm.memory = base.iso(work), "8G"
    vm.boot(300)
    vm.wait("pgrep -u liveuser -x plasmashell", 120, "the stick's desktop")
    vm.wait("curl -sfo /dev/null https://cachyos.org", 60, "a network")
    vm.shot("the stick", still=False)

    # As its graphical installer leaves it, for somebody in Portugal who reads English.
    (vm.share / "settings.json").write_text(json.dumps({
        **base.settings("bare"), "luks_passphrase": DISK, "user_shell": "/usr/bin/fish", "locale": "en_US.UTF-8", "xkbmap": "pt", "console_keymap": "pt-latin1"}))
    (vm.share / "finish").write_text(base.FINISH % ("bare", USER))
    (vm.share / "finish").chmod(0o755)
    vm.run("""sed -i '1a set -- "${@/%btrfs-assistant-git/btrfs-assistant}"' /usr/bin/pacstrap""")
    begun = time.time()
    try:
        vm.run("cachyos-installer --config /run/vm/settings.json", 1500, log=vm.texts / "installer.log")
    finally:
        vm.text("cachyos-install.log", vm.run("cat /tmp/cachyos-install.log", check=False))
    print(f"CachyOS is on the disk after {time.time() - begun:.0f} s", flush=True)
    vm.text("disk.txt", vm.run("lsblk -fp; findmnt", check=False))

    begun = time.time()
    (vm.share / "nova").write_text("bash /run/vm/install.sh --package /run/vm/packages/*.zst\necho $? >/tmp/nova.status\nsleep 1000\n")
    vm.run("systemd-run --user -M liveuser@.host --collect konsole -e bash /run/vm/nova")
    vm.wait("pgrep -x cryptsetup", 60, "the question for the disk's password")
    time.sleep(2)
    vm.shot("the disk is encrypted", still=False)
    vm.type(DISK + "\n")
    vm.wait("pgrep -x arch-chroot", 60, "the installer in the new system")
    time.sleep(6)
    vm.shot("the one question", still=False)
    vm.key("enter")
    time.sleep(25)
    vm.shot("Nova goes on the disk", still=False)
    vm.wait("test -s /tmp/nova.status", 900, "the installer's end")
    vm.shot("Nova is on the disk", still=False)
    print(f"Nova is on the disk after {time.time() - begun:.0f} s", flush=True)
    vm.check("the installer ends well", "" if vm.run("cat /tmp/nova.status").strip() == "0" else "it does not")
    vm.check("nothing of it stays mounted", vm.run("findmnt -rno TARGET | grep nova; ls -d /run/nova-disk*", check=False).replace("ls: cannot access '/run/nova-disk*': No such file or directory", ""))
    vm.off()

    vm.iso, vm.memory = None, "6G"
    power_on(vm, "for the first time")
    told(vm, "stick")
    stage(vm)
    first_start(vm, "stick")
    keys = vm.me("hyprctl -j getoption input:kb_layout | jq -r .str")
    vm.check("the keys are those chosen in CachyOS's installer", "" if keys.strip() == "pt" else keys)
    vm.check("a snapshot from before Nova is there", "" if vm.ok("snapper --csvout list --columns type | grep -x pre") else vm.run("snapper list"))
    vm.check("its packages are whole", vm.run("pacman -Dk | grep -v '^No'; pacman -Qkq nova nova-wallpapers nova-keyring", check=False))

    vm.cable(False)
    hour(vm)
    looks = "readlink -f ~/.local/state/nova/current/background; nova theme current"
    used = vm.me(looks)
    vm.off()
    power_on(vm, "the next morning")
    vm.log_in(picture="login screen the next morning")
    vm.shot("the desktop the next morning")
    vm.check("it looks as it was left", "" if vm.me(looks) == used else f"{used} => {vm.me(looks)}")
    vm.well("the next morning")


def unpacked(vm):
    """nova pack and unpack, in the running session."""
    now = "nova theme current; jq -cS . ~/.config/nova/shell.json"
    vm.me("nova theme set nord && nova bar transparent true && sleep 2 && nova pack /tmp/mine.tar.gz")
    packed = vm.me(now)
    vm.me("nova theme set white && nova bar transparent false && sleep 2")
    vm.check("the look and the bar change", "" if vm.me(now) != packed else packed)
    vm.text("unpack.txt", vm.me("nova unpack /tmp/mine.tar.gz"))
    time.sleep(5)
    vm.shot("unpacked")
    vm.check("what was packed comes out as it was, and stays", "" if vm.me(now) == packed else vm.me(now))


def store(vm):
    """The App Center at a new computer: apps at once, Flathub's a little later, and no password."""
    menu(vm, "app center")
    opened(vm, "App Center")
    begun = time.time()
    time.sleep(3)
    vm.shot("the app center for the first time")
    vm.wait("test -e /var/lib/flatpak/appstream/flathub/x86_64/active/appstream.xml", 180, "Flathub's list")
    print(f"Flathub's list is there after {time.time() - begun:.0f} s", flush=True)
    time.sleep(6)
    vm.shot("the app center with Flathub's apps")
    vm.check("the App Center asks for nothing", "it asks to be set up" if vm.find("Set up") else "")
    close_all(vm)


def text(vm):
    """CachyOS as it starts with no desktop: the one command, one question, and no restart."""
    begun = time.time()
    vm.run("sed -i 's,:/bin/bash$,:/usr/bin/fish,' /etc/passwd")
    vm.wait("systemctl is-active getty@tty1", 60, "a text login")
    vm.key("ctrl+alt+f1", 1)
    vm.type(USER + "\n")
    time.sleep(1)
    vm.type(PASSWORD + "\n")
    vm.wait(f"pgrep -t tty1 -u {USER}", 20, "a login on the console")
    time.sleep(3)
    vm.type("bash /run/vm/install.sh --package /run/vm/packages/*.zst\n")
    vm.wait("pgrep -t tty1 -x sudo", 60, "the question for the password")
    time.sleep(1)
    vm.shot("one question", still=False)
    vm.type(PASSWORD + "\n")
    time.sleep(20)
    vm.shot("on its way", still=False)
    vm.wait("systemctl is-active nova-login.service || grep -q 'Type reboot' /dev/vcs1", 600, "the login screen")
    if not vm.ok("systemctl is-active nova-login.service"):
        vm.shot("it says to restart")  # with a newer kernel than the base has
        vm.reboot()
    vm.wait(GREETER, 60, "the login screen")
    print(f"from the command to the login screen: {time.time() - begun:.0f} s", flush=True)
    told(vm, "text")
    first_start(vm, "text")
    vm.press("Close window")
    vm.press("Terminal")
    time.sleep(4)
    vm.shot("the first terminal")
    vm.log_out()
    vm.reboot()
    vm.log_in()
    vm.shot("after a restart")
    vm.check("CachyOS Hello stays away", "it is there" if vm.ok(HELLO) else "")
    store(vm)
    unpacked(vm)
    vm.well("after a restart")

