"""One day of a student who also programs, in two halves: each step is walked
from its start to its end as a person does it, and looked at. One that fails
does not keep the next from its turn. STEPS="printer stick" in the environment
walks those alone."""
import os
import re
import time

from computer import PASSWORD, USER
from first_hour import close_all, menu, opened, windows
from scenes import put
from vm import Failed

HOME = f"/home/{USER}"
SCHOOL, NAME, SECRET = "Northfield School", "sam@northfield.example", "two flat whites"

# A wireless card and, in a network of its own, a school's router: each has a
# name and a password of their own there, and nobody the computer knows vouches
# for its certificate, as in most schools.
ROUTER = f"""
set -e
pacman -S --noconfirm --needed hostapd dnsmasq iw >/dev/null
mkdir -p /run/school; cd /run/school
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj /CN=radius.northfield.example -keyout key.pem -out cert.pem 2>/dev/null
printf '%s\\n' '* PEAP' '"{NAME}" MSCHAPV2 "{SECRET}" [2]' >users
modprobe mac80211_hwsim radios=2
udevadm settle
card=$(ls -d /sys/class/net/*/phy80211 | tail -1); name=$(basename "$(dirname "$card")"); phy=$(cat "$card/name")
ip netns add school
iw phy "$phy" set netns name school
printf '%s\\n' interface=$name driver=nl80211 'ssid={SCHOOL}' hw_mode=g channel=6 wpa=2 wpa_key_mgmt=WPA-EAP rsn_pairwise=CCMP \\
  ieee8021x=1 eap_server=1 eap_user_file=/run/school/users ca_cert=/run/school/cert.pem server_cert=/run/school/cert.pem private_key=/run/school/key.pem >router.conf
ip netns exec school ip link set lo up
ip netns exec school ip addr add 10.77.0.1/24 dev $name
ip netns exec school hostapd -B router.conf
ip netns exec school dnsmasq --interface=$name --dhcp-range=10.77.0.10,10.77.0.90 --no-resolv --address=/#/10.77.0.1
"""

SHEET = """<svg xmlns="http://www.w3.org/2000/svg" width="595" height="842" font-family="Inter" font-size="14">
<text x="60" y="100" font-size="28" font-weight="bold">Exercise sheet four</text>
<text x="60" y="150">1. A boat crosses a river of 80 m at 4 m/s. Where does it land?</text>
<text x="60" y="180">2. How long does a stone fall from a tower of 45 m?</text>
<text x="60" y="210">3. Draw the forces on a ladder at a wall.</text></svg>"""

TABLE = """<svg xmlns="http://www.w3.org/2000/svg" width="900" height="500" font-family="Inter" font-size="44"><rect width="900" height="500" fill="white"/>
<text x="60" y="120">Timetable</text><text x="60" y="230">Wednesday 10:15 Physics</text><text x="60" y="330">Thursday 08:30 Chemistry</text></svg>"""

# A printer in the school's network, a device of its own with a name of its own
# there: resolved hears no name from the computer it runs on. It is from CUPS's
# package, which the computer itself does not have yet.
PRINTER = """
set -e
mkdir -p /tmp/printed /tmp/cups; chmod 777 /tmp/printed
pacman -Swdd --noconfirm --cachedir /tmp/cups cups >/dev/null
bsdtar -xf /tmp/cups/cups-[0-9]*.pkg.tar.zst -C /tmp/cups usr/bin/ippeveprinter
ip netns add printer
ip link add school0 type veth peer name eth0 netns printer
ip addr add 10.78.0.1/24 dev school0; ip link set school0 up
ip -n printer link set lo up; ip -n printer addr add 10.78.0.2/24 dev eth0; ip -n printer link set eth0 up
systemd-run --quiet --unit=school-printer ip netns exec printer unshare -mu sh -c '
  hostname northfield-laser; mount -t tmpfs tmpfs /run; mkdir /run/dbus
  dbus-daemon --system --fork --nopidfile; avahi-daemon -D; sleep 2
  exec /tmp/cups/usr/bin/ippeveprinter -d /tmp/printed -k -p 8631 -M Northfield -m Laser "School Printer"'
"""

# A course's page, which says in its title what reached it.
COURSE = """<!doctype html><meta charset=utf-8><title>Physics course</title>
<style>body{font:20px sans-serif;margin:40px;max-width:640px}a{display:block;margin:16px 0}#box{border:3px dashed #888;padding:50px;margin:16px 0}img{max-width:400px}</style>
<h1>Physics course</h1><a href="measurements.zip" download>Measurements</a><a href="sheet.pdf">The sheet</a>
<a href="mailto:teacher@northfield.example?subject=Sheet%20four">Write to the teacher</a>
<input type=file id=pick><div id=box>Drop the homework here</div><p id=said>Nothing handed in</p><img id=picture>
<script>
const say = text => said.textContent = document.title = text
box.ondragover = event => event.preventDefault()
box.ondrop = event => { event.preventDefault(); say("Dropped " + (event.dataTransfer.files[0] || {}).name) }
pick.onchange = () => say("Chosen " + pick.files[0].name)
document.onpaste = event => { const file = event.clipboardData.files[0]; if (file) { say("Pasted " + file.type); picture.src = URL.createObjectURL(file) } }
</script>"""


def titled(vm, words, timeout=15):
    try:
        opened(vm, words, timeout)
        return ""
    except Failed as never:
        return str(never)


def course(vm):
    """The course's page, by the address a person types."""
    vm.press("Browser", 1)
    opened(vm, "firefox", 40)
    time.sleep(3)
    for patience in (10, 10, 30):  # The first time, its welcome comes over what is typed.
        vm.key("ctrl+l", 0.3)
        vm.type("localhost:8000\n")
        if not titled(vm, "Physics course", patience):
            break
    opened(vm, "Physics course", 1)
    time.sleep(1)


def floating(vm, words):
    """Whether the window with this in its title floats: "true" or "false"."""
    return vm.me(f"""hyprctl -j clients | jq -r --arg w "{words}" '[.[] | select(.title | ascii_downcase | contains($w | ascii_downcase))][0].floating'""").strip()


# ------------------------------------------------------------------- morning

def unlock(vm):
    vm.press("Lock screen")
    vm.wait("test \"$(/run/vm/as nova-shell lock state)\" = secure", 10, "the lock")
    time.sleep(2)
    vm.type(PASSWORD + "\n")
    vm.wait("test \"$(/run/vm/as nova-shell lock state)\" = unlocked", 10, "the desktop after the password")
    vm.shot("unlocked")


def school_wifi(vm):
    vm.press("Network panel", 1)
    vm.wait(f"/run/vm/as 'nmcli -g SSID dev wifi' | grep -q '{SCHOOL}'", 40, "the school's network to be found")
    vm.shot("the school's network")
    vm.click_on(SCHOOL)
    time.sleep(1)
    vm.shot("the school asks who it is")
    vm.type(NAME + "\n")
    vm.type(SECRET + "\n")
    time.sleep(3)
    vm.shot("joining the school's network", still=False)
    time.sleep(17)
    vm.shot("a school nobody vouches for")
    if vm.find("Join without checking"):
        vm.click_on("Join without checking")
    vm.wait("nmcli -t -f TYPE,STATE dev | grep -q '^wifi:connected'", 60, "the school's Wi-Fi")
    vm.shot("on the school's network")


def notes_and_pdf(vm):
    menu(vm, "lecture notes", "the notes in the menu")
    opened(vm, "Lecture notes")
    menu(vm, "exercise sheet", "the sheet in the menu")
    opened(vm, "Exercise sheet")
    time.sleep(3)
    vm.shot("notes and a pdf side by side")
    vm.check("a PDF is beside the notes, not over them", "" if floating(vm, "Exercise sheet") == "false" else "it floats")


def download(vm):
    course(vm)
    vm.shot("the course's page")
    vm.click_on("Measurements")
    time.sleep(4)
    vm.shot("a zip from the web")
    vm.check("it is in Downloads", "" if vm.ok(f"ls {HOME}/Downloads/measurements.zip") else vm.run(f"ls -R {HOME} | head -40"))
    menu(vm, "measurements", "the zip in the menu")
    time.sleep(6)
    vm.shot("the zip opened")
    vm.check("something opens a zip", "" if len(windows(vm)) > 1 or vm.ok(f"find {HOME} -name 'Monday.csv' | grep .") else f"open: {windows(vm)}")


def save_elsewhere(vm):
    course(vm)
    vm.click_on("The sheet", button="right")
    time.sleep(1)
    vm.shot("right click on a link")
    vm.click_on("Save Link As")
    time.sleep(3)
    vm.shot("where to save it")
    vm.click_on("Documents")
    time.sleep(1.5)
    vm.shot("in documents")
    vm.click_on("Save")
    time.sleep(2)
    vm.check("a file from the web goes into the folder picked", "" if vm.ok(f"ls {HOME}/Documents/sheet.pdf") else vm.run(f"find {HOME} -name 'sheet*'"))


def hand_in(vm):
    course(vm)
    vm.click_on("Browse...")
    time.sleep(3)
    vm.shot("which file to hand in")
    vm.click_on("Documents")
    time.sleep(1)
    vm.type("homework")
    time.sleep(1.5)
    vm.shot("looking for the homework")
    vm.key("enter", 1.5)
    vm.check("a file is chosen for a page", titled(vm, "Chosen Homework"))
    vm.press("Files", 3)
    vm.click_on("Documents")
    vm.key("enter", 2)
    vm.shot("files beside the page")
    (x, y), (to_x, to_y) = vm.find("Homework.pdf") or (0, 0), vm.find("Drop the homework here") or (0, 0)
    vm.drag(x, y - 50, to_x, to_y)
    time.sleep(2)
    vm.shot("the homework dropped into the page")
    vm.check("a file is dragged from Files into a page", titled(vm, "Dropped Homework"))


def mail(vm):
    course(vm)
    vm.click_on("Write to the teacher")
    time.sleep(5)
    vm.shot("writing to the teacher")


def marked_picture(vm):
    course(vm)
    vm.press("Screenshot", 1.5)
    vm.drag(40, 120, 700, 420)
    time.sleep(2)
    vm.shot("a part of the page taken")
    vm.click(1778, 1098)
    time.sleep(4)
    vm.shot("marking it up")
    vm.click(1394, 61)  # the pen
    vm.drag(1000, 480, 1400, 690)
    time.sleep(1)
    vm.shot("marked")
    vm.press("Copy", 1)
    vm.shot("the marked one copied")
    vm.key("escape", 1.5)
    vm.shot("done marking")
    vm.click(1000, 900)
    vm.press("Paste", 2)
    vm.shot("pasted into the page")
    vm.check("a marked picture is pasted into a page", titled(vm, "Pasted image/png"))


def words_in_a_picture(vm):
    menu(vm, "timetable")
    time.sleep(4)
    vm.shot("a picture with words")
    vm.press("Copy text from the screen", 2)
    vm.shot("taking the words")
    if not vm.ok("command -v tesseract"):
        vm.press("Nova menu", 0.8)
        vm.type("text")
        vm.shot("words of a picture in the menu")
        raise Failed("nothing reads a picture's words, and all that is said is a command")
    vm.drag(*(960 - 420, 600 - 250), *(960 + 420, 600 + 250))
    time.sleep(6)
    vm.shot("the words taken")
    vm.check("the words of a picture are copied", "" if "Wednesday" in (said := vm.me("wl-paste", check=False)) else f"copied: {said!r}")


def stick(vm):
    vm.press("Files", 3)
    vm.click_on("Documents")
    vm.key("enter", 2)
    vm.click_on("Homework.pdf")
    vm.press("Copy", 1)
    vm.plug_stick("SCHOOL")
    time.sleep(3)
    vm.shot("a stick plugged in", still=False)
    vm.click(1630, 108)  # Open, before the notification goes.
    time.sleep(3)
    vm.shot("the stick opened")
    vm.press("Paste", 3)
    vm.shot("the homework on the stick")
    vm.check("a file is copied onto the stick", "" if vm.ok("ls /run/media/*/SCHOOL/Homework*") else vm.run("ls -R /run/media", check=False))
    close_all(vm)
    vm.press("Files", 3)
    vm.shot("the stick in Files")
    # The sign beside its name.
    vm.click(139 if vm.ok("command -v dolphin") else 257, vm.find("SCHOOL")[1])
    time.sleep(4)
    vm.shot("the stick ejected")
    vm.check("the stick can be pulled out", "" if not vm.ok("findmnt -rno TARGET | grep SCHOOL") else "it is still mounted")
    vm.unplug_stick()


def printer(vm):
    vm.run(PRINTER, 120)
    menu(vm, "printer")
    time.sleep(2)
    vm.shot("printers for the first time")
    offer = next((words for words in ("Install...", "Turn on...") if vm.find(words)), None)
    if offer:
        vm.click_on(offer)
        time.sleep(2)
        vm.shot("the password for printing")
        vm.type(PASSWORD + "\n")
        vm.wait("systemctl is-active cups.socket", 180, "printing, after one password")
        vm.check("printing stays on", "" if vm.ok("systemctl is-enabled cups.socket") else "it is off after the next start")
    else:
        vm.click_on("Add printer...")
    vm.wait("! pgrep -f '[l]pinfo --timeout'", 40, "the look for printers")
    time.sleep(4)
    vm.shot("the printers near")
    vm.text("lpinfo.txt", vm.me("lpinfo --timeout 15 -l -v; nova-printers discover", check=False))
    vm.click_on("School Printer", timeout=30)
    time.sleep(3)
    vm.shot("the school's printer picked")
    vm.key("enter", 1)
    vm.shot("the school's printer being added", still=False)
    vm.wait("lpstat -a | grep . && ! pgrep -x lpadmin", 60, "the printer to be added")
    time.sleep(3)
    vm.shot("the school's printer added")
    close_all(vm)
    menu(vm, "exercise sheet")
    opened(vm, "Exercise sheet")
    time.sleep(3)
    vm.key("ctrl+p", 5)
    vm.shot("printing the sheet")
    # Firefox has the PDFs beside KDE. What its dialog's buttons say is not
    # read from a picture.
    firefox = "firefox" in str(windows(vm))
    if firefox:
        vm.click(1586, 208)  # where to print
        time.sleep(1)
    vm.click_on("School_Printer")
    time.sleep(3)
    vm.shot("the school's printer chosen")
    if firefox:
        vm.click(1665, 1049)  # Print
    else:
        vm.key("enter")
    try:
        vm.wait("ls /tmp/printed/* | grep . && ! lpstat -o | grep .", 60, "the sheet at the printer")
    finally:
        vm.shot("the sheet printed")
        vm.text("printed.txt", vm.run("lpstat -t; ls -l /tmp/printed; file /tmp/printed/*; tail -n 40 /var/log/cups/error_log", check=False))


# ------------------------------------------------------------------- evening

def talk(vm):
    menu(vm, "exercise sheet")
    opened(vm, "Exercise sheet")
    vm.plug_screen(1920, 1080)
    try:
        at_the_projector(vm)
    finally:
        vm.shot("before the projector goes")
        vm.unplug_screen()
        time.sleep(5)
    vm.shot("the projector gone")
    vm.check("its windows are still there", "" if len(windows(vm)) == 2 else str(windows(vm)))


def at_the_projector(vm):
    time.sleep(6)
    vm.shot("a projector plugged in")
    vm.shot("on the projector", screen=1)
    vm.press("Nova menu", 0.8)
    vm.type("mirror")
    time.sleep(1)
    vm.shot("mirror in the menu")
    vm.key("enter", 2.5)
    vm.shot("where mirroring is")
    # The pointer's pad spans both screens, which are of a width.
    vm.click(1156 // 2, 503)  # the projector, in the arrangement
    time.sleep(1)
    for choice in ("Extended display", "Mirror of"):
        vm.shot(f"before {choice}")
        at = vm.find(choice)
        if not at:
            raise Failed(f"{choice!r} is not on the screen")
        vm.click(at[0] // 2, at[1])
        time.sleep(1)
    # It goes back by itself 15 s after, unless it is kept: the button after the
    # one that has the keyboard, as to read the screen takes too long here.
    vm.shot("mirrored", still=False)
    vm.key("tab", 0.3)
    vm.key("enter", 1)
    time.sleep(18)
    vm.shot("mirrored and kept")
    vm.shot("the projector mirrored", screen=1)
    vm.check("the projector shows the same", "" if vm.me("hyprctl -j monitors all | jq -r '.[] | select(.name == \"Virtual-2\") | .mirrorOf'").strip() not in ("none", "") else vm.me("hyprctl monitors all"))


def appointment(vm):
    vm.press("Calendar", 1.2)
    vm.shot("the calendar's card")
    vm.key("escape")
    menu(vm, "calendar")
    opened(vm, "Calendar")
    time.sleep(1)
    vm.key("n", 1.2)
    vm.shot("a new event")
    vm.type("Physics exam")
    vm.key("enter", 1.5)
    vm.shot("the event saved")
    kept = vm.run(f"cat {HOME}/.local/share/nova/calendar/calendar.ics", check=False)
    vm.text("calendar.ics", kept)
    vm.check("the event is kept", "" if "Physics exam" in kept else "calendar.ics has it not")
    close_all(vm)
    begins = re.findall(r"^DTSTART[^:\n]*:\d{8}T(\d\d)(\d\d)", kept, re.M)
    before = re.findall(r"^TRIGGER[^:\n]*:-PT?(\d+)([MHD])", kept, re.M)
    if not begins or not before:
        vm.check("a new event reminds of itself", f"no reminder in it: {kept}")
        return
    minutes = int(before[-1][0]) * {"M": 1, "H": 60, "D": 1440}[before[-1][1]]
    at = int(begins[-1][0]) * 60 + int(begins[-1][1]) - minutes - 1
    vm.run(f"timedatectl set-ntp false; date -s '{at // 60 % 24:02}:{at % 60:02}:50'")
    time.sleep(25)
    vm.shot("its reminder", still=False)
    vm.check("the reminder comes", "" if vm.find("Physics exam") else "it is not on the screen")


def music(vm):
    menu(vm, "harbour song", "a song in the menu")
    time.sleep(5)
    vm.shot("a song playing")
    players = vm.me("busctl --user list | grep -o 'org.mpris.MediaPlayer2[^ ]*'", check=False)
    vm.check("the media keys reach the player", "" if players.strip() else "no player is on the bus")
    vm.key("audioplay", 1.2)
    vm.shot("paused by the key", still=False)
    state = vm.me(f"busctl --user get-property {players.split()[0] if players.split() else 'none'} /org/mpris/MediaPlayer2 org.mpris.MediaPlayer2.Player PlaybackStatus", check=False)
    vm.check("the play key pauses the song", "" if "Paused" in state else state or "no answer")
    vm.key("volumeup", 0.6)
    vm.shot("louder", still=False)
    vm.press("Lock screen", 3)
    vm.key("audioplay", 1.5)
    vm.shot("playing at the lock screen", still=False)
    vm.type(PASSWORD + "\n")
    vm.wait("test \"$(/run/vm/as nova-shell lock state)\" = unlocked", 10, "the desktop")


def timer(vm):
    vm.press("Nova menu", 0.8)
    vm.type("timer")
    time.sleep(1.5)
    vm.shot("timer in the menu")
    vm.key("ctrl+a")
    vm.type("timer 1 min")
    time.sleep(1.5)
    vm.shot("a timer of a minute")
    vm.key("enter", 1.5)
    vm.shot("the timer set")
    vm.check("a timer can be set", "" if "timer" in vm.me("systemctl --user list-timers --all --no-legend | grep -i 'nova-timer'", check=False) else "nothing counts down")
    time.sleep(61)
    vm.shot("the timer over", still=False)


def night(vm):
    menu(vm, "night light", "night light in the menu")
    time.sleep(3)
    vm.shot("night light")
    close_all(vm)
    menu(vm, "dark mode", "dark mode in the menu")
    time.sleep(2)
    vm.shot("where dark mode is")


def programming(vm):
    vm.press("Terminal", 2)
    vm.type("git --version; mkdir -p boats; cd boats; git init; ls -la\n")
    time.sleep(2)
    vm.shot("git in a terminal")
    vm.check("git is there", "" if vm.ok("command -v git") else "it is not installed")
    vm.press("Editor", 4)
    vm.shot("the editor")
    vm.press("Browser", 5)
    vm.shot("terminal editor and browser")
    vm.press("Focus window to the left", 0.8)
    vm.press("Swap window to the right", 0.8)
    vm.shot("swapped")
    vm.press("Full screen", 1.5)
    vm.shot("one of them full screen")
    vm.press("Full screen", 1)
    vm.key("super+1", 0.5)
    close_all(vm)
    vm.press("Terminal", 2)
    vm.type("cd boats; nova-launch-editor boat.py\n")
    time.sleep(4)
    vm.shot("a file opened in the editor from the terminal")


def many_windows(vm):
    names = ["Essay", "Boat race", "Server log", "Chemistry", "Shopping", "Latin", "Budget", "Recipes", "History", "Club", "Travel", "Garden"]
    for number, name in enumerate(names):
        vm.key(f"super+{number // 3 + 1}", 0.4)
        vm.me(f"setsid -f foot -o locked-title=yes -T '{name}' >/dev/null 2>&1")
        time.sleep(0.8)
    vm.key("super+5", 0.4)
    menu(vm, "exercise sheet")
    opened(vm, "Exercise sheet")
    menu(vm, "lecture notes")
    opened(vm, "Lecture notes")
    vm.key("super+1", 0.6)
    vm.shot("fifteen windows")
    vm.key("alt+tab", 0.8)
    vm.shot("alt tab")
    vm.press("Nova menu", 0.8)
    vm.type("budget")
    time.sleep(1.5)
    vm.shot("an open window in the menu")
    vm.key("enter", 1.5)
    vm.shot("the window found")
    there = vm.me("hyprctl -j activewindow | jq -r .title").strip()
    vm.check("an open window is found by its name", "" if there == "Budget" else f"{there} is in front")


def hung(vm):
    menu(vm, "lecture notes")
    opened(vm, "Lecture notes")
    time.sleep(2)
    pid = vm.me("hyprctl -j activewindow | jq .pid").strip()
    vm.run(f"kill -STOP {pid}")
    vm.type("still there?")
    vm.click(960, 600)
    time.sleep(12)
    vm.shot("an app that hangs")
    vm.press("Close window", 1)
    time.sleep(10)
    vm.shot("closing what hangs")
    # Hyprland's own question is not drawn here, where no graphics card is.
    menu(vm, "force quit")
    time.sleep(1)
    vm.shot("which app to end")
    vm.key("enter", 2)
    vm.shot("what hung is gone")
    vm.check("what hangs can be ended", "" if not vm.ok(f"kill -0 {pid}") else "it is still there")
    vm.run(f"kill -KILL {pid}", check=False)


def low_battery(vm):
    sys = "/sys/module/test_power/parameters"
    vm.run(f"modprobe test_power battery_capacity=40 ac_online=off usb_online=off battery_status=discharging; echo off >{sys}/ac_online; echo off >{sys}/usb_online")
    time.sleep(4)
    vm.shot("on battery")
    vm.run(f"echo 9 >{sys}/battery_capacity")
    time.sleep(6)
    vm.shot("battery low")
    vm.press("Power panel", 1.5)
    vm.shot("the power panel")
    vm.key("escape")
    vm.run(f"echo on >{sys}/ac_online; echo charging >{sys}/battery_status")
    time.sleep(4)
    vm.shot("charging")
    vm.run(f"echo 90 >{sys}/battery_capacity")


def next_day(vm):
    course(vm)
    menu(vm, "lecture notes")
    opened(vm, "Lecture notes")
    vm.key("super+2", 0.5)
    vm.press("Terminal", 2)
    vm.press("Files", 3)
    vm.key("super+1", 0.5)
    was = sorted(kind for kind, _ in windows(vm))
    vm.me("setsid -f nova-timer --over '10 minutes' '' >/dev/null 2>&1")
    time.sleep(2)
    vm.shot("time is up", still=False)
    vm.press("System menu", 1)
    vm.type("log out")
    time.sleep(0.8)
    vm.key("enter", 1)
    vm.shot("log out")
    vm.log_out(lambda: vm.key("enter"))
    vm.log_in()
    time.sleep(12)
    vm.shot("the next day")
    vm.check("what was not closed yesterday is not back", "" if not vm.find("Time is up") else "the timer of yesterday is up")
    vm.text("windows.txt", f"before: {was}\nafter: {sorted(kind for kind, _ in windows(vm))}\n")


MORNING = [unlock, school_wifi, notes_and_pdf, download, save_elsewhere, hand_in, mail, marked_picture, words_in_a_picture, stick, printer]
EVENING = [talk, appointment, music, timer, night, programming, many_windows, hung, low_battery, next_day]


def stage(vm):
    """What a student has by now."""
    vm.run(f"runuser -u {USER} -- xdg-user-dirs-update", check=False)
    put(vm, "Documents/Lecture notes.txt", "Lecture notes\n\nThe boat drifts as far as the river flows while it crosses.\n")
    put(vm, "course/index.html", COURSE)
    put(vm, "course/Monday.csv", "hour,level\n9,1.2\n10,1.4\n")
    put(vm, "sheet.svg", SHEET)
    put(vm, "table.svg", TABLE)
    vm.run(f"""cd {HOME} && mkdir -p Documents Pictures Music Downloads && rsvg-convert -f pdf -o course/sheet.pdf sheet.svg && rm sheet.svg
      cp course/sheet.pdf 'Documents/Exercise sheet four.pdf'; cp course/sheet.pdf Documents/Homework.pdf
      rsvg-convert -o Pictures/Timetable.png table.svg; rm table.svg
      (cd course && python3 -c "import zipfile; z = zipfile.ZipFile('measurements.zip', 'w'); z.write('Monday.csv', 'Measurements/Monday.csv')")
      rm -rf /srv/course; mv course /srv/course
      ffmpeg -loglevel error -y -f lavfi -i sine=330:d=240 -metadata title='Harbour Song' -metadata artist='Mira Lind' 'Music/Harbour Song.flac'
      chown -R {USER}:{USER} {HOME}""")
    vm.run(f"systemd-run --quiet --uid={USER} --unit=course python3 -m http.server 8000 --bind 127.0.0.1 --directory /srv/course")


def day(steps):
    wanted = os.environ.get("STEPS", "").split()
    steps = [step for step in steps if not wanted or step.__name__ in wanted]

    def walk(vm):
        beside = vm.ok("pacman -Q plasma-workspace")
        if beside:  # Its login screen offers the desktop chosen last, once there was one.
            vm.choose("plasma")
            vm.reboot()
            vm.log_in("plasma")
            time.sleep(8)
            vm.log_out("busctl --user call org.kde.Shutdown /Shutdown org.kde.Shutdown logout")
        vm.install(picture=False)
        if beside:
            vm.choose("nova")
        vm.reboot()
        vm.wait("curl -sfo /dev/null https://cachyos.org", 60, "a network")
        stage(vm)
        if school_wifi in steps:
            vm.run(ROUTER, 120)
            vm.cable(False)
        vm.log_in()
        close_all(vm)
        for step in steps:
            name = step.__name__.replace("_", " ")
            begun = time.time()
            try:
                step(vm)
            except Exception as error:
                vm.shot(f"{name} stopped here", still=False)
                vm.check(f"{name}: a person gets through", f"{type(error).__name__}: {error}")
            print(f"{name}: {time.time() - begun:.0f} s", flush=True)
            vm.key("escape")
            vm.key("super+1", 0.3)
            close_all(vm)
            if step is school_wifi:
                # School is out: its router has one address for every name.
                vm.run("pkill hostapd", check=False)
                vm.cable(True)
                vm.wait("curl -sfo /dev/null https://cachyos.org", 60, "a network")
            vm.well(f"after {name}")
    return walk
