"""How long a menu that CachyOS's tools wrote is only in the disk's own memory."""
import json
import re

LOOK = r"""
import os, time
stat, out, menu, count = open('/sys/block/vda/stat'), open('/root/menu-log', 'a', buffering=1), None, None
while True:
    stat.seek(0)
    n = int(stat.read().split()[15])
    try:
        s = os.stat('/boot/limine.conf'); m = (s.st_ino, s.st_size)
    except OSError:
        m = 'none'
    now = time.time()
    if n != count: print(f'{now:.3f} flush {n}', file=out); count = n
    if m != menu: print(f'{now:.3f} menu {m}', file=out); menu = m
    time.sleep(0.001)
"""


def gaps(vm, what, begun=True):
    """The tool writes the menu out some 15 ms after it is renamed: the first flush after that is what saves it."""
    log = [line.split(" ", 2) for line in vm.run("cat /root/menu-log; : >/root/menu-log").splitlines()]
    vm.text(f"{what}.txt", "\n".join(" ".join(line) for line in log))
    flushes = [float(at) for at, kind, _ in log if kind == "flush"]
    menus = [float(at) for at, kind, value in log if kind == "menu" and value != "none"][begun:]
    found = [next((flush for flush in flushes if flush > at + 0.02), at + 99) - at for at in menus]
    print(what, "gaps in ms:", [round(1000 * gap) for gap in found], flush=True)
    vm.check(f"{what}: a new menu is on the disk within 150 ms", "" if found and max(found) < 0.15 else f"{[round(1000 * gap) for gap in found]} ms")


def measure(version, test):
    def steps(vm):
        for path in (vm.share / "install.sh",):
            text = path.read_text()
            path.write_text(older(text, version))
        vm.run(f"cat >/root/look.py <<'END'\n{LOOK}\nEND\nnohup python3 /root/look.py >/dev/null 2>&1 &")
        vm.install(picture=False)
        gaps(vm, "installer")
        written_out = "/usr/lib/nova/bin/nova-written-out"
        vm.run(f"cat >{written_out} <<'END'\n{older(vm.run('cat ' + written_out), version)}\nEND")
        vm.reboot()
        vm.log_in()
        test.close_all(vm)
        kernel, _ = test.older_kernel(vm)
        vm.run(f"rm -f /root/menu-log; nohup python3 /root/look.py >/dev/null 2>&1 &")
        test.begin_update(vm)
        test.updated(vm)
        gaps(vm, "update")
        vm.run("/usr/lib/nova/bin/nova-written-out pacman -S --noconfirm --needed cowsay; /usr/lib/nova/bin/nova-written-out pacman -R --noconfirm cowsay", 200)
        gaps(vm, "a small package", begun=False)
    return steps


def older(text, version):
    if version != "soon":
        text, n = re.subn(r"i < 600; i\+\+", "i < 60; i++", text); assert n == 1
        text, n = re.subn(r"sleep 0\.1( \|\| true)?\n  done\n  boot_written # first.*\n", r"sleep 1\1\n  done\n", text); assert n == 1
    if version == "before":
        text, n = re.subn(r' && sync "\$folder"', "", text); assert n == 1
    return text
