"""The pictures on the website and in the README: Nova on a laptop-sized
screen, 1920x1200 at scale 1.25, with a made-up person's week and files.
Every picture is the real thing; only the content is staged."""
import datetime
import subprocess
import time

from computer import USER

HOME = f"/home/{USER}"
BATTERY = "modprobe test_power battery_capacity=82 ac_online=off battery_status=discharging"  # a laptop's
MONITOR = 'hl.monitor({ output = "", mode = "preferred", position = "auto", scale = 1.25 })\n'

WEEK = [  # day from Monday, from, to, what
    (0, "09:30", "10:00", "Stand-up"), (0, "14:00", "15:30", "Sketch the poster"),
    (1, "09:00", "11:30", "Write chapter three"), (1, "15:00", "16:00", "Call with the printer"),
    (2, "11:00", "12:00", "Dentist"), (2, "14:30", "17:00", "Plan the exhibition"),
    (3, "09:30", "10:00", "Stand-up"), (3, "12:30", "13:30", "Lunch with Mira"), (3, "18:30", "20:00", "Climbing"),
    (4, "10:00", "11:00", "Plan next week"), (4, "15:30", "17:00", "Choose the photos"),
    (5, "09:00", "12:30", "Hike to the lake"), (6, "19:00", "21:00", "Dinner with friends"),
]
TASKS = ["Send the photos to Mira", "Book the train", "Water the plants"]

DOCUMENTS = {
    "Exhibition.md": """# The exhibition

Twelve photographs of the harbour, taken before sunrise
between March and June.

- Large prints for the long wall, small ones by the window
- The map of where each was taken goes beside the door
- Opening on Friday at six

## Still to do

- Ask the printer about the heavier paper
- Write the labels: place, month, hour
- Lend the good lamp from the library
""",
    "Chapter three.md": "# Chapter three\n\nThe boats were still out when the fog came in.\n",
    "Letter to the printer.txt": "Hello,\n\ntwelve prints, please, on the matt paper we looked at.\n",
    "Prices.csv": "print,size,price\nharbour,60x90,120\nlighthouse,40x60,80\n",
}
ABOUT = "clear; fastfetch --logo cachyos_small -s Title:Separator:OS:Kernel:Packages:Shell:WM:Theme:Font:Terminal:Memory:Disk:Break:Colors"


def calendar():
    monday = datetime.date.today() - datetime.timedelta(datetime.date.today().weekday())
    lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Nova//Calendar//EN"]
    for number, (day, begin, end, what) in enumerate(WEEK):
        date = (monday + datetime.timedelta(day)).strftime("%Y%m%d")
        lines += ["BEGIN:VEVENT", f"UID:event-{number}@nova", f"DTSTAMP:{date}T000000Z", f"DTSTART:{date}T{begin.replace(':', '')}00",
                  f"DTEND:{date}T{end.replace(':', '')}00", f"SUMMARY:{what}", "END:VEVENT"]
    for number, what in enumerate(TASKS):
        lines += ["BEGIN:VTODO", f"UID:task-{number}@nova", f"DTSTAMP:{monday:%Y%m%d}T000000Z", f"SUMMARY:{what}", "STATUS:NEEDS-ACTION", "END:VTODO"]
    return "\r\n".join(lines + ["END:VCALENDAR", ""])


def put(vm, path, content):
    (vm.share / "put").write_text(content)
    vm.run(f"install -D -o {USER} -g {USER} -m 644 /run/vm/put '{HOME}/{path}'")


def stage(vm):
    """Before the login: the files and the hour."""
    said = vm.run("/usr/lib/nova/nova-apps-apply setup 2>&1", 120, check=False)
    vm.check("the App Center sets up Flathub", "" if vm.status == 0 else said)
    vm.run("timedatectl set-ntp false; date -s 10:24")
    put(vm, ".local/share/nova/calendar/calendar.ics", calendar())
    for name, said in DOCUMENTS.items():
        put(vm, f"Documents/{name}", said)
    vm.run(f"chown -R {USER}:{USER} {HOME}")


def sharp(vm):
    """The display's scale: after the first login, which makes an account Nova's."""
    put(vm, ".config/nova/hypr/monitors.lua", MONITOR)
    vm.me("hyprctl reload")
    vm.wait("test \"$(/run/vm/as 'hyprctl -j monitors | jq .[0].scale')\" = 1.25", 15, "the display at 125 %")


def settle(vm):
    """After the first login as well: the display's scale, and the App Center's
    list, which comes over the network."""
    sharp(vm)
    # As a unit of theirs: polkit lets only who is logged in fetch it.
    said = vm.me("systemd-run --user --wait --pipe --quiet --setenv=PATH nova-apps-refresh 2>&1", timeout=240, check=False)
    vm.check("Flathub's list of apps arrives", "" if vm.status == 0 else said)


def picture(vm, name):
    vm.move(vm.size[0] - 1, vm.size[1] - 1)
    vm.still(20)
    vm.look(vm.work / "scene.png")
    (vm.work / "scenes").mkdir(exist_ok=True)
    subprocess.run(["convert", vm.work / "scene.png", "-quality", "90", vm.work / "scenes" / f"{name}.jpg"], check=True)
    (vm.work / "scene.png").rename(vm.shots / f"{len(list(vm.shots.glob('*.png'))) + 1:02}-{name}.png")


def scenes(vm, opens, close_all):
    def theme(name):
        vm.me(f"nova theme set {name}", check=False)
        time.sleep(1)

    def terminal(count, command):
        vm.press("Terminal")
        opens(vm, count, "a terminal")
        time.sleep(0.5)
        vm.type(command + "\n")

    def in_four_themes():
        """Settings in each, close enough to read."""
        folder = vm.work / "scenes"
        names = ["tokyo-night", "catppuccin-latte", "gruvbox"]
        for name in names:
            close_all(vm)
            theme(name)
            vm.me("nova-settings appearance")
            opens(vm, 1, "Settings")
            picture(vm, f"theme-{name}")
        theme("adaptive")
        adaptive, tokyo, latte, gruvbox = [["(", folder / f"{name}.jpg", "-gravity", "center", "-crop", "1280x800+0+0", "+repage", "-resize", "960x600", ")"]
                                           for name in ["settings"] + [f"theme-{name}" for name in names]]
        subprocess.run(["convert", "(", *adaptive, *tokyo, "+append", ")", "(", *latte, *gruvbox, "+append", ")",
                        "-append", "-quality", "90", folder / "themes.jpg"], check=True)

    theme("adaptive")
    terminal(1, "btop")
    terminal(2, ABOUT)
    terminal(3, "clear; cat Documents/Exhibition.md")
    time.sleep(3)
    picture(vm, "desktop")
    vm.press("Nova menu")
    picture(vm, "menu")
    vm.key("escape")
    close_all(vm)

    for name, open_it in {
        "calendar": "nova-calendar week", "calculator": "nova-calculator 1920/1.25",
        "settings": "nova-settings appearance", "store": "nova-shell shell summon nova.store '{}'",
        "quicklook": f"! command -v nautilus || {{ setsid -f nautilus {HOME}/Documents >/dev/null 2>&1; sleep 4; }}; gdbus call --session --dest org.gnome.NautilusPreviewer"
                     f" --object-path /org/gnome/NautilusPreviewer --method org.gnome.NautilusPreviewer2.ShowFile file://{HOME}/Documents/Exhibition.md '' false ''",
    }.items():
        said = vm.me(open_it + " 2>&1", check=False)
        vm.check(f"{name} opens", "" if vm.status == 0 else said)
        time.sleep(8 if name == "store" else 1.5)
        picture(vm, name)
        if name == "settings":
            in_four_themes()
        vm.key("escape")
        time.sleep(0.5)
        close_all(vm)

    vm.press("Lock screen")
    vm.wait("test \"$(/run/vm/as nova-shell lock state)\" = secure", 10, "the lock")
    picture(vm, "lock")
