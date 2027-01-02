"""The same computer started again and again, with Nova or without it, and how
often it does not come up; then, what its processors were doing."""
import json
import pathlib
import subprocess
import time

from vm import Failed, overlay, say

LINES = r"""
for file in /boot/limine.conf; do
  sed -i -E 's/^( *cmdline: .*)$/\1 console=ttyS0,115200 console=tty0 ignore_loglevel/' "$file"
done
sync /boot; grep -c ttyS0 /boot/limine.conf
"""


def tell(vm, log, before, name):
    """What a computer that does not come up is doing; then the plug, and again."""
    for what in ("info status", "info cpus", "info registers -a"):
        said = vm.command("human-monitor-command", **{"command-line": what})
        say(f"{what}\n{said[:9000]}")
    for i in range(2):
        vm.shot(f"{name} {i}", still=False)
        time.sleep(20)
    said = vm.command("human-monitor-command", **{"command-line": "info registers -a"})
    say("40 s later\n" + "\n".join(line for line in said.splitlines() if "RIP" in line))
    say("the serial line since:\n" + log.read_bytes()[before:].decode("utf8", "replace").replace("\x1b", "^")[-6000:])
    vm.pull_the_plug()
    vm.boot(120)
    say("with the plug pulled and put back, it starts")


def firsts(serial):
    """A new computer each time: Nova put on it, and the first restart after that."""
    def go(vm):
        log, began, times, lost = vm.work / "serial.log", time.time(), [], 0
        base = pathlib.Path(json.loads(subprocess.check_output(["qemu-img", "info", "-U", "--output=json", vm.disk]))["full-backing-filename"]).parent
        while True:
            vm.install(picture=False)
            if serial:
                vm.run(LINES)
            before, start = log.stat().st_size, time.time()
            try:
                vm.reboot(100)
                times.append(time.time() - start)
            except (Failed, TimeoutError) as why:
                lost += 1
                say(f"computer {len(times) + lost} did not come up: {why}")
                tell(vm, log, before, f"lost {lost}")
            if time.time() - began > 24 * 60:
                break
            vm.pull_the_plug()
            vm.disk.unlink()
            vm.disk, vm.firmware = overlay(base, vm.work)
            vm.boot()
            vm.wait("curl -sfo /dev/null https://cachyos.org", 60, "a network")
        say(f"{len(times) + lost} new computers, {lost} lost; {min(times):.0f} to {max(times):.0f} s each")
        vm.check("every first restart came up", f"{lost} did not" if lost else "")
    return go


def boots(nova, serial):
    def go(vm):
        if nova:
            vm.install(picture=False)
        if serial:
            say("lines told to speak: " + vm.run(LINES).strip())
        log, began, times, lost = vm.work / "serial.log", time.time(), [], 0
        while time.time() - began < 20 * 60:
            before, start = log.stat().st_size, time.time()
            try:
                vm.reboot(75)
                times.append(time.time() - start)
                # Up, or still starting: a person restarts at any moment.
                time.sleep((len(times) % 4) * 4)
                continue
            except (Failed, TimeoutError) as why:
                lost += 1
                say(f"start {len(times) + lost} did not come up: {why}")
            tell(vm, log, before, f"lost {lost}")
        say(f"{len(times)} starts, {lost} lost; {min(times):.0f} to {max(times):.0f} s each")
        vm.check("every start came up", f"{lost} did not" if lost else "")
    return go
