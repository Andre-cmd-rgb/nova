"""What the screen shows before the login screen and after the desktop: the
firmware's logo with Nova's under it, Limine's menu, and the question for an
encrypted disk. And what there was before, given back to the byte.

start      from power on to power off as CachyOS has it and as Nova does; the menu by a
           key and with another system in it; the plug pulled while it is written
password   the question on screens of several sizes, with logos of several kinds
"""
import re
import subprocess
import time

from computer import USER
from login import GREETER, film
from vm import Failed

LIMINE, PLYMOUTH = "/boot/limine.conf", "/etc/plymouth/plymouthd.conf"
SCREEN = "/usr/lib/nova/nova-boot-screen"
HEAD, ENTRIES = (rf"sed {how} {LIMINE}" for how in (r"'/^\//,$d'", r"-n '/^\//,$p'"))
NOVA_IN_IT = "for image in /boot/*/*/initramfs; do lsinitcpio $image | grep -m1 themes/nova/; done"


def up(vm):
    vm.booted()
    vm.wait(f"systemctl is-active getty@tty1 || {GREETER}", 90, "a login")


def took(vm, name):
    """By systemd's word."""
    vm.wait("systemd-analyze", 120, "the end of the start")
    print(f"{name}: {vm.run('systemd-analyze | head -1').strip()}", flush=True)


def power_on(vm, name, seconds=25):
    """Off, and the film of the next start, and how long two more take."""
    vm.off()
    vm.start()
    film(vm, name, seconds, wide=1920)
    up(vm)
    took(vm, name)
    vm.text(f"{name}.txt", vm.run("systemd-analyze; ls -l /boot/*/*/initramfs; systemd-analyze critical-chain; systemd-analyze blame; journalctl -b --no-pager -o short-monotonic | grep -iE 'plymouth|drm|bgrt|fb0|fbcon|nova-login'", check=False))
    for _ in range(2):
        vm.off()
        vm.boot()
        took(vm, name)


def shut_down(vm, name):
    vm.run("sync; systemctl --no-block poweroff")
    film(vm, name, 30, wide=1920)
    vm.process.wait(60)


def timed(vm, what, command):
    begun = time.time()
    said = vm.run(command, 300)
    print(f"{what}: {time.time() - begun:.1f} s {said.strip()}", flush=True)


def by_a_key(vm):
    """As docs/faq.md says it."""
    vm.start()
    for _ in range(24):
        vm.key("down", 0.5)
    vm.shot("the menu by a key", still=False)
    vm.check("an arrow key shows the menu", "" if vm.find("Snapshots") else "it is not on the screen")
    vm.key("home")
    for key in ("down", "down", "enter", "down"):
        vm.key(key, 0.5)
    vm.shot("its snapshots", still=False)
    vm.key("enter", 0.7)
    vm.shot("one of them", still=False)
    vm.pull_the_plug()


def another_system(vm):
    """Somebody who chooses between two systems goes on doing so, in Nova's black."""
    vm.boot()
    before = vm.run(f"cat {LIMINE}")
    lines = ["", "/+Other systems and bootloaders", "    //Windows Boot Manager", "    comment: Windows", "    protocol: efi", "    path: boot():/EFI/Microsoft/Boot/bootmgfw.efi"]
    vm.run(f"printf '%s\\n' {' '.join(repr(line) for line in lines)} >>{LIMINE}; {SCREEN} set")
    vm.off()
    vm.start()
    film(vm, "with another system", 25, wide=1920)
    vm.booted()
    vm.run(f"head -n -{len(lines)} {LIMINE} >/run/menu; cat /run/menu >{LIMINE}; {SCREEN} set")
    vm.check("without the other system it is as it was", "" if vm.run(f"cat {LIMINE}") == before else vm.run(HEAD))


def plug_pulled(vm):
    """While the menu is written again and again, and while the initramfs is built."""
    entries = vm.run(ENTRIES)
    for seconds in (2.1, 3.4, 2.7, 4.2):
        vm.run(f"systemd-run --collect bash -c 'while :; do {SCREEN} part-limine off; {SCREEN} part-limine on; echo >>/run/vm/turns; done'")
        time.sleep(seconds)
        vm.pull_the_plug()
        vm.boot()
        vm.check(f"it starts after the power went while the menu was written ({seconds} s)", "" if vm.run(ENTRIES) == entries else vm.run(f"cat {LIMINE}"))
    print("the menu was written", 2 * len((vm.share / "turns").read_text()), "times", flush=True)
    for way, seconds in (("off", 4), ("on", 9)):
        vm.run(f"systemd-run --collect {SCREEN} {way}")
        time.sleep(seconds)
        vm.pull_the_plug()
        vm.boot()
        vm.run(f"{SCREEN} {way}", 300)
        nova = vm.run(NOVA_IN_IT, check=False).strip()
        vm.check(f"what was cut off on its way {way} can be done again", "" if bool(nova) == (way == "on") else f"in the initramfs: {nova or 'nothing of Nova'}")


def start(vm):
    given = [vm.run(command) for command in (f"cat {PLYMOUTH}", HEAD)]
    power_on(vm, "CachyOS's start")
    shut_down(vm, "CachyOS's end")
    vm.boot()
    vm.install(picture=False)
    log = vm.run("cat /var/log/nova-install.log")
    built = len(re.findall(r"Creating .*initcpio image: '/tmp/limine", log))
    vm.check("the initramfs is built once", "" if built == 1 else f"{built} times")
    vm.check("with Nova's picture in it", "" if vm.run(NOVA_IN_IT, check=False) else "it is not there")
    vm.text("limine.conf", vm.run(f"cat {LIMINE} {PLYMOUTH}"))
    for what, way in (("once more, with nothing to do", "on"), ("off", "off"), ("on again", "on")):
        timed(vm, f"the boot screen {what}", f"{SCREEN} {way}")

    power_on(vm, "Nova's start")
    up(vm)
    vm.shot("the login screen")
    vm.log_in()
    vm.run("systemctl --no-block reboot")
    film(vm, "a restart", 40, wide=1920)
    up(vm)
    shut_down(vm, "Nova's end")
    by_a_key(vm)
    another_system(vm)
    plug_pulled(vm)

    vm.run("/usr/lib/nova/bin/nova-login off", 300)
    now = [vm.run(command) for command in (f"cat {PLYMOUTH}", HEAD)]
    for what, before, after in zip(("plymouth's settings", "the head of Limine's menu"), given, now):
        vm.check(f"off gives back {what}", "" if before == after else after)
    vm.check("and nothing of Nova is in the initramfs", vm.run(NOVA_IN_IT, check=False))
    vm.off()
    vm.start()
    film(vm, "CachyOS's start given back", 20)


# The question

def logos(vm):
    """What a firmware may have drawn: a wide logo as a laptop's, a large low one, one as large as the screen, and none."""
    for name, size, shape in (("maker", "768x256", "roundrectangle 60,80 708,176 20,20"), ("large", "1100x620", "roundrectangle 40,40 1060,580 60,60"),
                              ("whole", "1920x1200", "circle 960,500 960,250"), ("none", None, None)):
        folder = vm.share / "logos" / name
        folder.mkdir(parents=True)
        if size:
            wide, high = map(int, size.split("x"))
            subprocess.run(["convert", "-size", size, "xc:black", "-fill", "#d9d9d9", "-draw", shape, "-type", "TrueColor", f"BMP3:{folder / 'image'}"], check=True)
            (folder / "xoffset").write_text(f"{(1920 - wide) // 2}\n")
            (folder / "yoffset").write_text(f"{max(0, 1200 * 382 // 1000 - high // 2)}\n")
    (vm.share / "violet").write_text("#!/bin/bash\nsleep 2.5\n[[ $(cat) == violet ]]\n")
    (vm.share / "violet").chmod(0o755)


def splash(vm, logo):
    """plymouth on the running computer, with this for the firmware's logo."""
    vm.run("systemctl stop nova-login question; plymouth quit; umount /sys/firmware/acpi/bgrt; systemctl mask --runtime --now getty@tty1", check=False)
    vm.run(f"mount --bind /run/vm/logos/{logo} /sys/firmware/acpi/bgrt && {SCREEN} set && systemctl restart plymouth-start")
    time.sleep(1.5)


def question(vm):
    vm.run("systemd-run --collect --unit=question plymouth ask-for-password --prompt='Please enter passphrase for disk cryptroot:' --number-of-tries=3 --command=/run/vm/violet")
    time.sleep(1)


def password(vm):
    vm.install(picture=False)
    logos(vm)
    vm.off()

    vm.start()
    vm.plug_screen(2560, 1440)
    film(vm, "the second of two screens", 25, screen=1, wide=1920)
    vm.booted()
    splash(vm, "maker")
    time.sleep(5)
    question(vm)
    vm.type("violet")
    for screen in (0, 1):
        vm.shot(f"two screens, {screen + 1}", still=False, screen=screen)
    vm.off()

    for size in ((1920, 1200), (2560, 1440), (3840, 2160), (1366, 768), (1024, 768)):
        vm.size, at = size, f"{size[0]}x{size[1]}"
        vm.boot()
        for logo in ("maker", "none", "large", "whole") if size == (1920, 1200) else ("maker", "none"):
            splash(vm, logo)
            time.sleep(5)
            vm.shot(f"{at} {logo}, slow", still=False)
            question(vm)
            vm.shot(f"{at} {logo}, the question", still=False)
            if size != (1920, 1200) or logo != "maker":
                vm.type("violet")
                vm.shot(f"{at} {logo}, typed", still=False)
                continue
            vm.type("wrong")
            vm.shot("typed", still=False)
            vm.key("enter", 1)
            vm.shot("being checked", still=False)
            time.sleep(3)
            vm.shot("a wrong one", still=False)
            vm.key("caps_lock", 0.5)
            vm.shot("wrong, and Caps Lock", still=False)
            vm.key("caps_lock", 0.5)
            vm.type("x" * 60 + "\n", 0)
            time.sleep(4)
            vm.type("v")
            vm.key("caps_lock", 0.5)
            vm.shot("Caps Lock", still=False)
            vm.key("caps_lock", 0.5)
            vm.type("iolet\n")
            time.sleep(4)
            vm.shot("the right one", still=False)
            vm.check("plymouth is still there", "" if vm.ok("plymouth --ping") else "it ended")
            vm.run("plymouth change-mode --updates; plymouth system-update --progress=42")
            vm.shot("installing updates", still=False)
        vm.check(f"{at}: plymouth is still there", "" if vm.ok("plymouth --ping") else "it ended")
        vm.off()
