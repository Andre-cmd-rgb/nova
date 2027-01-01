"""What an app can throw at the desktop, run as the person on the session bus:

  flood.py notifications <how many> <seed>     as fast as they go, of every kind
  flood.py tray <kind> <seconds>               an icon: fine, hang, pictures, menu or restless
  flood.py player <kind> <seconds>             a media player: fine, hang, nonsense or restless
"""
import os
import random
import sys
import time

import dbus
import dbus.mainloop.glib
import dbus.service
from gi.repository import GLib

ANY = dbus.PROPERTIES_IFACE


def picture(width, height, data, channels=4):
    stride = min(width * channels, 2**31 - 1)
    return dbus.Struct((dbus.Int32(width), dbus.Int32(height), dbus.Int32(stride), dbus.Boolean(channels == 4), dbus.Int32(8),
                        dbus.Int32(channels), dbus.ByteArray(data)), signature="iiibiiay")


def notifications(bus, count, seed):
    dice = random.Random(seed)
    server = dbus.Interface(bus.get_object("org.freedesktop.Notifications", "/org/freedesktop/Notifications"), "org.freedesktop.Notifications")
    bodies = ["", "Short.", "word " * 60_000, "a" * 500_000, "<b>" * 20_000, "<b><i>not</b> closed <a href='x:", "<img src='file:///dev/zero'>&#0;&bad;",
              "line\n" * 5_000, "\u202e\u2066 هذا نص طويل \U0001f469\u200d\U0001f469\u200d\U0001f467" * 200, "%s%n\x1b[31m"]
    icons = ["", "no-such-icon", "/no/such/file.png", "file:///etc/passwd", "/dev/zero", "firefox", "../../../../etc/shadow", "x" * 5000]
    hints = [
        lambda: {}, lambda: {"image-data": picture(64, 64, os.urandom(64 * 64 * 4))}, lambda: {"image-data": picture(4000, 4000, b"\0" * 100)},
        lambda: {"image-data": picture(-5, 10, b"")}, lambda: {"image-data": picture(2**30, 2**30, b"\1" * 64)}, lambda: {"image-path": "/dev/random"},
        lambda: {"urgency": dbus.Byte(2)}, lambda: {"urgency": "loud"}, lambda: {"value": dbus.Int32(-40)}, lambda: {"desktop-entry": "x" * 9000},
        lambda: {"transient": True}, lambda: {"image-data": "a string"},
    ]
    actions = [[], ["default", "Open"], [str(n) for n in range(400)], ["odd"], ["a" * 9000, "b" * 9000]]
    began, answers, waiting = time.monotonic(), [], [count]

    def done(answer):
        answers.append(answer)
        waiting[0] -= 1

    for n in range(count):
        server.Notify(f"app {n % 7}", dbus.UInt32(answers[-1] if answers and dice.random() < 0.1 and isinstance(answers[-1], int) else 0), dice.choice(icons),
                      dice.choice(["", f"Number {n}", "S" * 20_000, "one\ntwo"]), dice.choice(bodies), dbus.Array(dice.choice(actions), signature="s"),
                      dbus.Dictionary(dice.choice(hints)(), signature="sv"), dbus.Int32(dice.choice([-1, 0, 1, 2000, -7])),
                      reply_handler=done, error_handler=done, timeout=60)
    bus.flush()
    sent = time.monotonic() - began
    loop = GLib.MainLoop()
    GLib.timeout_add(50, lambda: bool(waiting[0] > 0) or loop.quit())
    GLib.timeout_add_seconds(60, loop.quit)
    loop.run()
    print(f"{count} sent in {sent:.1f} s, {len(answers)} answered after {time.monotonic() - began:.1f} s", flush=True)


class Thing(dbus.service.Object):
    """An object whose properties are a function's, answered or not."""

    def __init__(self, bus, path, name, properties, hang=False):
        super().__init__(bus, path)
        self.name, self.properties, self.hang = name, properties, hang

    @dbus.service.method(ANY, in_signature="ss", out_signature="v", async_callbacks=("good", "bad"))
    def Get(self, _, word, good, bad):
        if not self.hang:
            good(self.properties()[word]) if word in self.properties() else bad(dbus.DBusException("no such thing"))

    @dbus.service.method(ANY, in_signature="s", out_signature="a{sv}", async_callbacks=("good", "bad"))
    def GetAll(self, _, good, bad):
        if not self.hang:
            good(self.properties())

    @dbus.service.signal(ANY, signature="sa{sv}as")
    def PropertiesChanged(self, name, changed, gone):
        pass


class Icon(Thing):
    @dbus.service.signal("org.kde.StatusNotifierItem", signature="")
    def NewIcon(self):
        pass

    @dbus.service.method("org.kde.StatusNotifierItem", in_signature="ii", out_signature="")
    def Activate(self, x, y):
        pass


class Menu(Thing):
    """A menu without an end: each entry has five more."""

    @dbus.service.method("com.canonical.dbusmenu", in_signature="iias", out_signature="u(ia{sv}av)")
    def GetLayout(self, parent, depth, names):
        def entry(number, levels):
            inside = [entry(number * 5 + n, levels - 1) for n in range(1, 6)] if levels else []
            about = {"label": "L" * 3000 if number % 7 == 0 else f"_Entry {number}", "children-display": "submenu", "icon-data": dbus.ByteArray(b"\x89PNG\r\n\x1a\nbroken")}
            return dbus.Struct((dbus.Int32(number), dbus.Dictionary(about, signature="sv"), dbus.Array(inside, signature="v")), signature="ia{sv}av")
        return dbus.UInt32(1), entry(int(parent), 4)

    @dbus.service.method("com.canonical.dbusmenu", in_signature="i", out_signature="b")
    def AboutToShow(self, number):
        return True

    @dbus.service.method("com.canonical.dbusmenu", in_signature="isvu", out_signature="")
    def Event(self, number, kind, data, when):
        pass


def tray(bus, kind, seconds):
    dice = random.Random(kind)
    fine = (dbus.Int32(22), dbus.Int32(22), dbus.ByteArray(os.urandom(22 * 22 * 4)))
    broken = [(dbus.Int32(22), dbus.Int32(22), dbus.ByteArray(b"\1\2\3")), (dbus.Int32(0), dbus.Int32(0), dbus.ByteArray(b"")), (dbus.Int32(-1), dbus.Int32(9), dbus.ByteArray(b"x")),
              (dbus.Int32(2**30), dbus.Int32(2**30), dbus.ByteArray(b"\xff" * 16)), (dbus.Int32(8000), dbus.Int32(8000), dbus.ByteArray(b"\xff" * 400))]

    def properties():
        pictures = broken if kind == "pictures" else [fine]
        return dbus.Dictionary({
            "Id": f"soak-{kind}", "Title": "Soak " + kind, "Category": "ApplicationStatus", "Status": "Active", "IconName": "/no/such.svg" if kind == "pictures" else "",
            "IconThemePath": "/dev" if kind == "pictures" else "", "IconPixmap": dbus.Array([dbus.Struct(one, signature="iiay") for one in pictures], signature="(iiay)"),
            "AttentionIconPixmap": dbus.Array([], signature="(iiay)"), "OverlayIconPixmap": dbus.Array([], signature="(iiay)"), "ItemIsMenu": False,
            "ToolTip": dbus.Struct(("", dbus.Array([], signature="(iiay)"), "T" * 5000, "<b>" * 100), signature="sa(iiay)ss"),
            "Menu": dbus.ObjectPath("/MenuBar"),
        }, signature="sv")

    name = f"org.kde.StatusNotifierItem-{os.getpid()}-1"
    hold = dbus.service.BusName(name, bus)
    icon = Icon(bus, "/StatusNotifierItem", "org.kde.StatusNotifierItem", properties, hang=kind == "hang")
    menu = Menu(bus, "/MenuBar", "com.canonical.dbusmenu", lambda: dbus.Dictionary({"Version": dbus.UInt32(3), "Status": "normal"}, signature="sv"))
    watcher = dbus.Interface(bus.get_object("org.kde.StatusNotifierWatcher", "/StatusNotifierWatcher"), "org.kde.StatusNotifierWatcher")
    watcher.RegisterStatusNotifierItem(name, reply_handler=lambda: None, error_handler=lambda error: print(error))
    if kind == "restless":
        GLib.timeout_add(10, lambda: icon.NewIcon() or True)
    stay(seconds)
    return hold, icon, menu, dice


class Player(Thing):
    pass


def player(bus, kind, seconds):
    dice, step = random.Random(kind), [0]

    def metadata():
        step[0] += 1
        about = {"mpris:trackid": dbus.ObjectPath(f"/track/{step[0]}"), "xesam:title": f"Song {step[0]}", "xesam:artist": dbus.Array(["Someone"], signature="s"),
                 "mpris:length": dbus.Int64(200_000_000), "mpris:artUrl": ""}
        if kind == "nonsense":
            about.update({"xesam:title": dice.choice(["t" * 300_000, 7, ""]), "xesam:artist": dice.choice(["not a list", dbus.Array([], signature="s")]),
                          "mpris:length": dice.choice([dbus.Int64(-5), "long", dbus.Double("nan")]),
                          "mpris:artUrl": dice.choice(["file:///dev/zero", "http://127.0.0.1:1/x", "data:image/png;base64,AAAA", "file:///tmp/soak-pipe", "x" * 50_000])})
        return dbus.Dictionary(about, signature="sv")

    def properties():
        return dbus.Dictionary({
            "Identity": "Soak", "DesktopEntry": "soak", "CanQuit": True, "CanRaise": False, "HasTrackList": False, "SupportedUriSchemes": dbus.Array([], signature="s"),
            "SupportedMimeTypes": dbus.Array([], signature="s"), "PlaybackStatus": dice.choice(["Playing", "Paused", "Dancing"]) if kind in ("nonsense", "restless") else "Playing",
            "LoopStatus": "None", "Rate": 1.0, "Shuffle": False, "Metadata": metadata(), "Volume": 1.0, "Position": dbus.Int64(5_000_000), "MinimumRate": 1.0, "MaximumRate": 1.0,
            "CanGoNext": True, "CanGoPrevious": True, "CanPlay": True, "CanPause": True, "CanSeek": True, "CanControl": True,
        }, signature="sv")

    hold = dbus.service.BusName(f"org.mpris.MediaPlayer2.soak{os.getpid()}", bus)
    thing = Player(bus, "/org/mpris/MediaPlayer2", "org.mpris.MediaPlayer2.Player", properties, hang=kind == "hang")
    if kind in ("restless", "nonsense"):
        GLib.timeout_add(20, lambda: thing.PropertiesChanged("org.mpris.MediaPlayer2.Player", dbus.Dictionary({"Metadata": metadata(), "PlaybackStatus": properties()["PlaybackStatus"]}, signature="sv"), dbus.Array([], signature="s")) or True)
    stay(seconds)
    return hold, thing


def stay(seconds):
    loop = GLib.MainLoop()
    GLib.timeout_add(int(float(seconds) * 1000), loop.quit)
    loop.run()


def main():
    what, *words = sys.argv[1:]
    bus = dbus.SessionBus(mainloop=dbus.mainloop.glib.DBusGMainLoop())
    if what == "notifications":
        notifications(bus, int(words[0]), words[1])
    else:
        {"tray": tray, "player": player}[what](bus, *words)
    os._exit(0)  # gone without a word, as an app that crashed


main()
