"""The system's services as they can be: there, late, gone, slow, or talking
nonsense. Good ones are python-dbusmock's; they hang by being stopped
(SIGSTOP), and a nonsense one is this file run as a program:

  services.py nonsense <bus name> <seed>
"""
import json
import random
import signal
import subprocess
import sys
import time

import dbus
import dbus.lowlevel

MOCK = "org.freedesktop.DBus.Mock"


def network(bus):
    nm = dbus.Interface(bus.get_object("org.freedesktop.NetworkManager", "/org/freedesktop/NetworkManager"), MOCK)
    card = nm.AddWiFiDevice("soak0", "wlan0", dbus.Int32(100))
    points = [nm.AddAccessPoint(card, f"point{n}", name, f"02:00:00:00:00:{n:02x}", dbus.UInt32(2), dbus.UInt32(5180 + 20 * n),
                                dbus.UInt32(540000), dbus.Byte(90 - n), dbus.UInt32(0x188))
              for n, name in enumerate(["Home", "Café <b>☕</b>", "x" * 32, "مقهى", "Neighbours"])]
    known = nm.AddWiFiConnection(card, "home", "Home", "wpa-psk")
    nm.AddActiveConnection(dbus.Array([card], signature="s"), known, points[0], "active", dbus.UInt32(2))
    nm.AddEthernetDevice("soak1", "eth7", dbus.Int32(30))


def bluetooth(bus):
    bluez = dbus.Interface(bus.get_object("org.bluez", "/"), "org.bluez.Mock")
    bluez.AddAdapter("hci0", "soak")
    for n, name in enumerate(["Headphones", "Maus", "لوحة المفاتيح"]):
        bluez.AddDevice("hci0", f"11:22:33:44:55:{n:02x}", name)


def battery(bus):
    upower = dbus.Interface(bus.get_object("org.freedesktop.UPower", "/org/freedesktop/UPower"), MOCK)
    upower.AddDischargingBattery("BAT0", "Soak", 64.0, dbus.Int64(7200))
    upower.SetupDisplayDevice(dbus.UInt32(2), dbus.UInt32(2), 64.0, 32.0, 50.0, 9.0, dbus.Int64(7200), dbus.Int64(0), True,
                              "battery-good", dbus.UInt32(1))


# What each is called on the bus, its template and its parameters, and what fills it.
SERVICES = {
    "NetworkManager": ("org.freedesktop.NetworkManager", "networkmanager", {}, network),
    "BlueZ": ("org.bluez", "bluez5", {}, bluetooth),
    "UPower": ("org.freedesktop.UPower", "upower", {"OnBattery": True, "DaemonVersion": "1.90"}, battery),
    "power profiles": ("org.freedesktop.UPower.PowerProfiles", "upower_power_profiles_daemon", {}, None),
}


class Service:
    def __init__(self, name):
        self.name = name
        self.bus_name, self.template, self.parameters, self.fill = SERVICES[name]
        self.process = None

    def _start(self, *command):
        self.stop()
        self.process = subprocess.Popen(command, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        bus = dbus.SystemBus(private=True)
        try:
            for _ in range(200):
                if bus.name_has_owner(self.bus_name):
                    return bus
                time.sleep(0.05)
            raise RuntimeError(f"the stand-in for {self.name} did not start")
        except BaseException:
            bus.close()
            raise

    def start(self):
        bus = self._start("python3", "-m", "dbusmock", "--system", "-t", self.template, "-p", json.dumps(self.parameters))
        if self.fill:
            self.fill(bus)
        bus.close()

    def nonsense(self, seed):
        self._start("python3", __file__, "nonsense", self.bus_name, str(seed)).close()

    def hang(self, on=True):
        self.process.send_signal(signal.SIGSTOP if on else signal.SIGCONT)

    def stop(self):
        if self.process:
            self.process.send_signal(signal.SIGCONT)
            self.process.kill()
            self.process.wait()
            self.process = None


# ---------------------------------------------------------------- nonsense

WORDS = ["Devices", "AllDevices", "ActiveConnections", "State", "Connectivity", "WirelessEnabled", "Version", "Powered", "Address", "Alias",
         "Name", "Connected", "Percentage", "OnBattery", "Type", "IsPresent", "TimeToEmpty", "Profiles", "ActiveProfile", "Icon", "IconName"]


def junk(dice):
    return dice.choice([
        lambda: dbus.Int32(-1), lambda: dbus.UInt64(2**64 - 1), lambda: dbus.Double("nan"), lambda: dbus.Double(-1e308), lambda: dbus.String(""),
        lambda: dbus.String("x" * 100_000), lambda: dbus.String("\u202e<b>%s%n</b>\n"), lambda: dbus.Boolean(True), lambda: dbus.ObjectPath("/"),
        lambda: dbus.ObjectPath("/does/not/exist"), lambda: dbus.Array([], signature="v"), lambda: dbus.Array([dbus.ObjectPath("/a")] * 500, signature="o"),
        lambda: dbus.Dictionary({"a": dbus.Dictionary({"b": 1}, signature="sv")}, signature="sv"), lambda: dbus.ByteArray(b"\xff\x00\xfe" * 50),
    ])()


def talk_nonsense(name, seed):
    import dbus.mainloop.glib
    from gi.repository import GLib

    dice = random.Random(seed)
    bus = dbus.SystemBus(mainloop=dbus.mainloop.glib.DBusGMainLoop())
    callers = set()

    def table():
        return dbus.Dictionary({word: junk(dice) for word in dice.sample(WORDS, 12)}, signature="sv")

    def answer(_, message):
        if message.get_type() != 1 or message.get_member() in ("NameAcquired", "NameLost"):
            return dbus.lowlevel.HANDLER_RESULT_NOT_YET_HANDLED
        callers.add(message.get_sender())
        if dice.random() < 0.2:
            reply = dbus.lowlevel.ErrorMessage(message, "org.nova.Nonsense", "no\nreason")
        else:
            reply = dbus.lowlevel.MethodReturnMessage(message)
            if message.get_member() == "GetAll" and dice.random() < 0.8:
                reply.append(table(), signature="a{sv}")
            elif message.get_member() == "GetManagedObjects" and dice.random() < 0.8:
                things = dbus.Dictionary({f"/nonsense/{n}": dbus.Dictionary({"org.bluez.Adapter1": table(), "org.bluez.Device1": table()}, signature="sa{sv}")
                                          for n in range(20)}, signature="oa{sa{sv}}")
                reply.append(things, signature="a{oa{sa{sv}}}")
            else:
                reply.append(junk(dice), signature="v")
        bus.send_message(reply)
        return dbus.lowlevel.HANDLER_RESULT_HANDLED

    def shout():
        for member, interface in (("PropertiesChanged", "org.freedesktop.DBus.Properties"), ("DeviceAdded", name), ("InterfacesAdded", "org.freedesktop.DBus.ObjectManager"), ("StateChanged", name)):
            word = dbus.lowlevel.SignalMessage(dice.choice(["/", "/" + name.replace(".", "/")]), interface, member)
            if member == "PropertiesChanged" and dice.random() < 0.7:
                word.append(name, table(), dbus.Array(["State"], signature="s"), signature="sa{sv}as")
            else:
                word.append(junk(dice), signature="v")
            bus.send_message(word)
        return True

    bus.add_message_filter(answer)
    bus.request_name(name)
    GLib.timeout_add(50, shout)
    GLib.MainLoop().run()


if __name__ == "__main__" and sys.argv[1:2] == ["nonsense"]:
    talk_nonsense(*sys.argv[2:4])
