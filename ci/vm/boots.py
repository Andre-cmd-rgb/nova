"""The same computer started again and again, with Nova or without it, and how
often it does not come up; then, what its processors were doing."""
import time

from vm import Failed, say

LINES = r"""
for file in /boot/limine.conf; do
  sed -i -E 's/^( *cmdline: .*)$/\1 console=ttyS0,115200 console=tty0 ignore_loglevel/' "$file"
done
sync /boot; grep -c ttyS0 /boot/limine.conf
"""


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
            for what in ("info status", "info cpus", "info registers -a"):
                said = vm.command("human-monitor-command", **{"command-line": what})
                say(f"{what}\n{said[:9000]}")
            for i in range(2):
                vm.shot(f"lost {lost} {i}", still=False)
                time.sleep(20)
            said = vm.command("human-monitor-command", **{"command-line": "info registers -a"})
            say("40 s later\n" + "\n".join(line for line in said.splitlines() if "RIP" in line))
            say("the serial line since:\n" + log.read_bytes()[before:].decode("utf8", "replace").replace("\x1b", "^")[-6000:])
            vm.pull_the_plug()
            vm.boot(120)
            say("with the plug pulled and put back, it starts")
        say(f"{len(times)} starts, {lost} lost; {min(times):.0f} to {max(times):.0f} s each")
        vm.check("every start came up", f"{lost} did not" if lost else "")
    return go
