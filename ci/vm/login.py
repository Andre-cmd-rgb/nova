"""Nova's own login screen as a person meets it: from power on to the desktop,
with parts of it broken, and with people it has not met before. Whatever
breaks, somebody at the keyboard gets in."""
import concurrent.futures
import re
import shlex
import subprocess
import time

from computer import PASSWORD, USER
from vm import Failed

TEXT = "pgrep -t tty1 -x 'agreety|agetty|login'"
GREETER = "ps -eo etimes=,comm= | awk '$1 >= 3 && $2 == \"quickshell\" { up = 1 } END { exit !up }'"


def emptiness(picture):
    """"black" or "one colour" for a screen with nothing on it, "little on one colour" for a pointer or a bar alone on it, and "" for a picture."""
    size, pixels = re.match(rb"P6\s+(\d+) \d+\s+255\s", picture), memoryview(picture)
    wide, body = int(size[1]) * 3, pixels[size.end():]
    rows = [body[at:at + wide] for at in range(0, len(body), wide)]
    ground = bytes(rows[-1][:3])
    other = sum(row != ground * (wide // 3) for row in rows)
    if other > len(rows) * 0.4:
        return ""
    return "little on one colour" if other else "black" if max(ground) < 8 else "one colour"


def film(vm, name, seconds, until=None, wide=960, screen=0):
    """What the screen shows, frame by frame, each named by its milliseconds; only what differs from the last. Gives what was empty, and for how long. It ends with the computer."""
    folder = vm.work / "film" / name
    folder.mkdir(parents=True)
    begun, seen, now = time.time(), None, vm.work / "now.ppm"
    empty, was, since, turns = {}, "", 0, []
    while time.time() - begun < seconds:
        at = int((time.time() - begun) * 1000)
        try:
            vm.command("screendump", filename=str(now), device="gpu", head=screen)
        except (Failed, OSError):
            time.sleep(0.1)
            if vm.process.poll() is None:
                continue
            turns.append(f"{at} off")
            break
        picture = now.read_bytes()
        if picture != seen:
            seen = picture
            if was:
                empty[was] = empty.get(was, 0) + at - since
            was, since = emptiness(picture), at
            if not turns or turns[-1].split(" ", 1)[1] != (was or "a picture"):
                turns.append(f"{at} {was or 'a picture'}")
            (folder / f"{at:06}.ppm").write_bytes(picture)
        if until and vm.ok(until):
            until, seconds = None, time.time() - begun + 3

    def smaller(frame):
        subprocess.run(["convert", frame, "-resize", f"{wide}x", "-quality", "85", frame.with_suffix(".jpg")], check=True)
        frame.unlink()
    with concurrent.futures.ThreadPoolExecutor() as pool:
        list(pool.map(smaller, folder.glob("*.ppm")))
    if was:
        empty[was] = empty.get(was, 0) + int((time.time() - begun) * 1000) - since
    print(f"{name}: " + (", ".join(f"{what} for {spent} ms" for what, spent in empty.items()) or "never empty") + "; from ms on: " + ", ".join(turns), flush=True)
    return empty


def melts(vm, what, empty):
    """From the login screen into the desktop, or back: a moment of the wallpaper's colour is all there may be between, and a frame or two with a pointer on it.
    Black is what Hyprland sets the screen up with until its first frame: 0.25 s on a laptop, 0.4 here, where nothing but the processor draws."""
    wrong = {"black": 600, "little on one colour": 200}
    vm.check(f"{what}: neither black nor something alone on an empty screen", ", ".join(f"{word} for {empty[word]} ms" for word, most in wrong.items() if empty.get(word, 0) > most))


def timings(vm, name):
    vm.text(name, vm.run("journalctl -b --no-pager -o short-monotonic -u nova-login -u plymouth-quit -u systemd-logind -t greetd -t nova-greeter -t systemd | tail -n 400", check=False))


def text_login(vm, what, breaking, mending, within=25):
    """With something broken, the login screen started anew: a text login on the first console, that lets a person in."""
    vm.run("systemctl stop nova-login; systemctl reset-failed nova-login; chvt 1", check=False)
    vm.run(breaking)
    begun = time.time()
    vm.run("systemctl start --no-block nova-login")
    came = None
    while time.time() - begun < 90:
        if vm.ok(TEXT):
            came = time.time() - begun
            break
        time.sleep(0.3)
    print(f"{what}: a text login after {came and round(came, 1)} s", flush=True)
    vm.check(f"{what}: a text login within {within} s", "" if came and came <= within else f"after {came} s")
    vm.shot(f"{what}")
    if came:
        prompt = vm.run(TEXT).split()[0]
        time.sleep(3)
        vm.check(f"{what}: the text login stays", "" if prompt in vm.run(TEXT, check=False).split() else "it was taken away again")
        vm.type(USER + "\n")
        time.sleep(1.5)
        vm.type(PASSWORD + "\n")
        time.sleep(3)
        vm.type("id -un; tty\n")
        vm.shot(f"{what}, logged in")
        vm.check(f"{what}: it lets a person in", "" if vm.ok(f"pgrep -t tty1 -u {USER}") and vm.ok("grep -qx tty1 /sys/class/tty/tty0/active") else "nobody is logged in on tty1")
        vm.key("ctrl+d")
    vm.run(mending)


def aside(file, instead):
    """Puts a program of a test's own in the place of one of the computer's, and the one back."""
    return (f"cp -a {file} {file}.kept && rm {file} && printf '%s\\n' '#!/bin/bash' {shlex.quote(instead)} >{file} && chmod 755 {file}",
            f"mv -f {file}.kept {file}")


def fresh(vm, what):
    vm.run("systemctl stop nova-login; systemctl reset-failed nova-login; chvt 1; systemctl start nova-login", check=False)
    begun = time.time()
    vm.wait(GREETER, 40, "the login screen")
    print(f"{what}: up after {time.time() - begun - 3:.1f} s", flush=True)
    vm.shot(what)


def asked(vm, option):
    """One of Hyprland's settings on the login screen."""
    return vm.run(f"runuser -u greeter -- env XDG_RUNTIME_DIR=/run/user/$(id -u greeter) hyprctl -i 0 {option}", check=False).strip()


def login(vm):
    vm.install(picture=False)
    vm.run("systemctl --no-block reboot")
    time.sleep(8)  # the old one's end
    film(vm, "power on", 50)
    vm.booted()
    vm.wait(GREETER, 60, "the login screen")
    vm.shot("login screen")
    timings(vm, "boot")
    errors = asked(vm, "configerrors")
    vm.check("Hyprland takes the login screen's settings", "" if errors in ("", "no errors") else errors)
    vm.text("blame", vm.run("systemd-analyze; systemd-analyze blame | head -40; systemd-analyze critical-chain nova-login.service", check=False))
    vm.type("wrong\n")
    time.sleep(4)
    vm.shot("wrong password")
    vm.type(PASSWORD)
    vm.key("enter")
    melts(vm, "the first login", film(vm, "enter", 25, until=f"pgrep -u {USER} -x quickshell"))
    vm.shot("desktop")
    vm.me("nova theme set gruvbox; nova input layouts de us", check=False)
    time.sleep(2)
    vm.text("look", vm.run("ls -lR /var/lib/nova; cat /var/lib/nova/login/people/*/keyboard.json", check=False))
    vm.run(f"loginctl terminate-user {USER}", check=False)
    melts(vm, "a logout", film(vm, "logout", 20, until=GREETER))
    vm.shot("login screen in gruvbox")
    timings(vm, "logout")
    keys = asked(vm, "getoption input:kb_layout")
    vm.check("the password is typed on the person's own layouts", "" if "de,us" in keys else keys)
    invisible = asked(vm, "getoption cursor:invisible")
    vm.check("the pointer is there", "" if re.search(r"(int|bool): (0|false)", invisible) else invisible)
    vm.type(PASSWORD)
    vm.key("enter")
    melts(vm, "a later login", film(vm, "enter again", 25, until=f"pgrep -u {USER} -x quickshell"))
    invisible = vm.me("hyprctl getoption cursor:invisible")
    vm.check("the pointer is on the desktop", "" if re.search(r"(int|bool): (0|false)", invisible) else invisible)
    vm.run(f"loginctl terminate-user {USER}", check=False)
    time.sleep(3)
    vm.run("rm /var/lib/nova/login/people/*/keyboard.json")

    text_login(vm, "no Hyprland", *aside("/usr/bin/Hyprland", "exit 1"))
    text_login(vm, "a shell that hangs", *aside("/usr/bin/quickshell", "exec sleep 1000"))
    text_login(vm, "a Hyprland that hangs", *aside("/usr/bin/Hyprland", "(sleep 0.4; kill -STOP $$) & exec -a Hyprland /usr/bin/Hyprland.kept \"$@\""))
    text_login(vm, "a login screen with a fault in it", "cp -a /usr/share/nova/shell/greeter.qml /run/kept.qml; echo '}' >>/usr/share/nova/shell/greeter.qml", "cp -a /run/kept.qml /usr/share/nova/shell/greeter.qml")
    text_login(vm, "no greetd settings", "mv /usr/share/nova/session/greetd.toml /run/", "mv /run/greetd.toml /usr/share/nova/session/")
    hide, back = aside("/usr/bin/Hyprland", "exit 1")
    text_login(vm, "no Hyprland and no agreety", hide + " && mv /usr/bin/agreety /run/", back + "; mv /run/agreety /usr/bin/", within=45)

    hide, back = aside("/usr/bin/getent", "[[ $* != passwd ]] || exec sleep 1000; exec /usr/bin/getent.kept \"$@\"")
    vm.run(hide)
    fresh(vm, "accounts that do not answer")
    vm.run(back)

    vm.run(f"chage -d 0 {USER}")
    fresh(vm, "before an expired password")
    vm.type(PASSWORD + "\n")
    time.sleep(4)
    vm.shot("an expired password")
    vm.key("ctrl+alt+f2")
    vm.wait("systemctl is-active getty@tty2", 20, "a console")
    time.sleep(1)
    vm.type(USER + "\n")
    time.sleep(1.5)
    vm.type(PASSWORD + "\n")
    time.sleep(2)
    vm.shot("its change on a console")
    vm.key("ctrl+c")
    vm.key("ctrl+alt+f1")
    time.sleep(2)
    vm.shot("back from the console")
    vm.run(f"chage -d -1 {USER}")

    vm.run("useradd -m -c 'Kid' kid && passwd -d kid")
    fresh(vm, "two people")
    vm.key("right")
    vm.shot("kid chosen")
    vm.key("enter")
    time.sleep(6)
    vm.check("an account without a password gets in by Enter", "" if vm.ok("pgrep -u kid -x Hyprland") else "it does not")
    vm.shot("kid after enter")
    vm.run("loginctl terminate-user kid", check=False)

    vm.run("mkdir /var/full; for size in 1G 64M 1M; do i=0; while fallocate -l $size /var/full/$size.$((i++)); do :; done; done; head -c 8M /dev/urandom >/var/full/rest; sync", check=False, timeout=120)
    vm.text("full", vm.run("df -h /; df -i /", check=False))
    vm.check("the disk is full", "it is not" if vm.ok("head -c 1M /dev/urandom >/var/lib/nova/x") else "")
    fresh(vm, "a full disk")
    vm.key("left")  # from kid, the last one
    vm.type(PASSWORD + "\n")
    time.sleep(12)
    vm.shot("a full disk, after enter")
    vm.check("a full disk: the desktop starts", "" if vm.ok(f"pgrep -u {USER} -x Hyprland") else "it does not")
    vm.run("rm -rf /var/full /var/lib/nova/x", check=False)
    timings(vm, "end")
