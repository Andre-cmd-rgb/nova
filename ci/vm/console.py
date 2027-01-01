"""Nova with no desktop around it: its commands on a text console, and over ssh."""
import time

from computer import PASSWORD, USER, Failed

# As if foot were installed long ago: the next update puts it on again.
OLD_FOOT = r"cd /var/lib/pacman/local && old=$(ls -d foot-[0-9]*) && sed -i '/^%VERSION%$/{n;s/.*/0-1/}' $old/desc && mv $old foot-0-1"


class Shell:
    """A person's, which the fourth console shows."""

    def __init__(self, vm, where, terminal):
        self.vm, self.where, self.terminal, self.told = vm, where, terminal, []

    def run(self, command, asks=False, within=30, password=PASSWORD, well=True, picture=None):
        """Types a command, and the password once the terminal no longer echoes: it asks for one or not, and ends, as it should."""
        vm = self.vm
        vm.run("rm -f /tmp/begun /tmp/ended", check=False)
        vm.type(f"clear; sudo -k; : >/tmp/begun; {command}; echo $? >/tmp/ended\n")
        # The shell's own prompt does not echo either, before it and after.
        asks_now = f"test -e /tmp/begun && stty -F {self.terminal} -a | grep -qE -- '(^| )-echo( |$)' && ! test -s /tmp/ended"
        asked, end = False, time.time() + within
        while time.time() < end and not vm.ok("test -s /tmp/ended"):
            if not asked and vm.ok(asks_now):
                asked = True
                time.sleep(0.3)
                if picture:
                    vm.shot(f"{self.where}, {picture}, the password")
                vm.type(password + "\n")
            time.sleep(0.3)
        ended = vm.run("cat /tmp/ended 2>/dev/null", check=False).strip()
        if not ended:
            vm.key("ctrl+c", 2)
        if picture:
            vm.shot(f"{self.where}, {picture}")
        shown = vm.run("fold -w $(stty -F /dev/tty4 size | cut -d' ' -f2) </dev/vcs4 | sed 's/ *$//' | cat -s", check=False).strip()
        self.told.append(f"== {command}: {ended or 'no end'}{', asked' if asked else ''}\n{shown}")
        vm.text(f"{self.where}.txt", "\n\n".join(self.told))
        wrong = [] if ended and (ended == "0") == well else [f"it ended with {ended or 'nothing'}"]
        if asked != asks:
            wrong.append("it asked for the password" if asked else "it did not ask for the password")
        vm.check(f"{self.where}: {command}", "\n".join(wrong + [shown]) if wrong else "")
        return shown


def settings(vm, shell, language, zone, asks):
    """asks: what the person at the computer sets without a password, and nobody else does."""
    shell.run(f"nova locale language {language}.UTF-8", asks)
    vm.check(f"{shell.where}: the language is there", "" if vm.ok(f"locale -a | grep -qx {language}.utf8") else vm.run("locale -a"))
    shell.run(f"nova time zone {zone}", asks)
    vm.check(f"{shell.where}: the time zone is set", "" if vm.run("timedatectl show -P Timezone").strip() == zone else vm.run("timedatectl"))
    shell.run("nova time network off", True)
    shell.run("nova time network on", True)
    vm.run("systemctl disable --now cups.socket", check=False)
    shell.run("nova printers start", True)
    vm.check(f"{shell.where}: printers are on", "" if vm.ok("systemctl is-enabled cups.socket && systemctl is-active cups.socket") else vm.run("systemctl status cups.socket", check=False))
    said = shell.run("nova restart bluetooth", True)
    vm.check(f"{shell.where}: what a notice would say is said there", "" if "Bluetooth restarted" in said else said)
    shell.run("nova login off", True)
    shell.run("nova login on", True)


def console(vm):
    vm.install(picture=False)
    vm.run("pacman -S --noconfirm --needed cups bluez openssh", 300)
    vm.run("/usr/lib/nova/nova-apps-apply install mousepad", 300)
    vm.check("the App Center's half: the app is there, and the boot menu written", "" if vm.ok("pacman -Q mousepad && ! pgrep -f '/limine-snapper-syn[c]'") else vm.run("pacman -Q mousepad; pgrep -af limine", check=False))
    vm.reboot()
    vm.at_login()
    vm.console("true")
    vm.wait("test -s /tmp/4.status", 20, "a shell on the console")

    here = Shell(vm, "console", "/dev/tty4")
    settings(vm, here, "it_IT", "Europe/Rome", False)
    here.run("nova restart wifi")
    here.run("systemctl restart bluetooth", True, password="mistyped", well=False)
    here.run("nova doctor")
    vm.run(OLD_FOOT)
    here.run("nova update", True, 400, picture="nova update")
    vm.check("the update is in", "" if vm.ok("jq -e '.phase == \"done\"' /run/nova-update/last && ! pacman -Q foot | grep -x 'foot 0-1'") else vm.run("cat /run/nova-update/last; pacman -Q foot", check=False))

    vm.run("systemctl start sshd")
    vm.type("clear; ssh -o StrictHostKeyChecking=accept-new localhost\n")
    time.sleep(4)
    vm.type(PASSWORD + "\n")
    vm.wait(f"pgrep -u {USER} -t pts/0 -x bash", 20, "a login over ssh")
    time.sleep(2)
    settings(vm, Shell(vm, "ssh", "/dev/pts/0"), "de_DE", "Asia/Tokyo", True)
    vm.check("no failed units but the mistyped password's", vm.run("systemctl --failed --no-legend --plain | grep -v polkit-agent-helper@", check=False))
    before = vm.run("cat /proc/sys/kernel/random/boot_id")
    vm.type("clear; nova system reboot\n")
    vm.booted()
    if vm.run("cat /proc/sys/kernel/random/boot_id") == before:
        raise Failed("nova system reboot over ssh: the computer did not restart")
    vm.at_login()
