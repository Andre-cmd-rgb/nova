"""An app that shares the screen through the portal, as OBS and the browsers do:
  sharer.py <log> [types=N] [persist=N] [token=FILE] [close-after=SECONDS]
A line of JSON for each thing that happens, and each second the frames that came.
SIGUSR1 writes the newest picture to <log>.ppm."""
import json
import os
import signal
import sys
import time

import gi
gi.require_version("Gst", "1.0")
from gi.repository import Gio, GLib, Gst

log = sys.argv[1]
options = dict(a.split("=", 1) for a in sys.argv[2:])
Gst.init(None)
bus = Gio.bus_get_sync(Gio.BusType.SESSION)
me = bus.get_unique_name()[1:].replace(".", "_")
DESKTOP, PATH = "org.freedesktop.portal.Desktop", "/org/freedesktop/portal/desktop"
loop, state = GLib.MainLoop(), {"frames": 0, "last": None, "session": None}


def tell(what, **more):
    with open(log, "a") as file:
        file.write(json.dumps({"at": time.strftime("%H:%M:%S"), "what": what, **more}) + "\n")


def ask(member, before, then):
    """A portal's request, and its answer."""
    token = f"{member.lower()}{os.getpid()}"
    request = f"{PATH}/request/{me}/{token}"

    def answered(_bus, _sender, _path, _iface, _signal, parameters):
        bus.signal_unsubscribe(heard)
        code, results = parameters.unpack()
        tell(member, answer=code, results={k: v for k, v in results.items()})
        if code == 0:
            then(results)
        else:
            loop.quit()
    heard = bus.signal_subscribe(DESKTOP, "org.freedesktop.portal.Request", "Response", request, None, 0, answered)
    try:
        bus.call_sync(DESKTOP, PATH, "org.freedesktop.portal.ScreenCast", member, before(token), None, 0, -1)
    except GLib.Error as error:
        tell(member + " failed", error=error.message)
        loop.quit()
    return request


def begin():
    ask("CreateSession", lambda t: GLib.Variant("(a{sv})", ({"handle_token": GLib.Variant("s", t), "session_handle_token": GLib.Variant("s", f"s{os.getpid()}")},)), select)


def select(results):
    state["session"] = results["session_handle"]
    bus.signal_subscribe(DESKTOP, "org.freedesktop.portal.Session", "Closed", state["session"], None, 0, lambda *_: (tell("session closed"), loop.quit()))
    wanted = {"types": GLib.Variant("u", int(options.get("types", 7))), "multiple": GLib.Variant("b", False), "cursor_mode": GLib.Variant("u", 2)}
    if "persist" in options:
        wanted["persist_mode"] = GLib.Variant("u", int(options["persist"]))
    if "token" in options and os.path.exists(options["token"]):
        wanted["restore_token"] = GLib.Variant("s", open(options["token"]).read())
    request = ask("SelectSources", lambda t: GLib.Variant("(oa{sv})", (state["session"], {"handle_token": GLib.Variant("s", t), **wanted})), start)
    if "close-after" in options:
        def give_up():
            tell("the app gives up")
            bus.call_sync(DESKTOP, request, "org.freedesktop.portal.Request", "Close", None, None, 0, -1)
        GLib.timeout_add_seconds(int(options["close-after"]), give_up)


def start(_results):
    ask("Start", lambda t: GLib.Variant("(osa{sv})", (state["session"], "", {"handle_token": GLib.Variant("s", t)})), play)


def play(results):
    if "token" in options and "restore_token" in results:
        open(options["token"], "w").write(results["restore_token"])
    node, about = results["streams"][0]
    fds = bus.call_with_unix_fd_list_sync(DESKTOP, PATH, "org.freedesktop.portal.ScreenCast", "OpenPipeWireRemote", GLib.Variant("(oa{sv})", (state["session"], {})), None, 0, -1, None, None)
    fd = fds[1].get(0)
    pipe = Gst.parse_launch(f"pipewiresrc name=src fd={fd} path={node} ! videoconvert ! video/x-raw,format=RGB ! appsink name=sink emit-signals=true sync=false max-buffers=2 drop=true")

    def frame(sink):
        state["frames"] += 1
        state["last"] = sink.emit("pull-sample")
        return Gst.FlowReturn.OK
    pipe.get_by_name("sink").connect("new-sample", frame)
    pipe.get_bus().add_signal_watch()
    pipe.get_bus().connect("message::error", lambda _b, m: tell("stream error", error=m.parse_error()[0].message))
    pipe.get_bus().connect("message::eos", lambda *_: tell("stream ended"))
    pipe.set_state(Gst.State.PLAYING)
    state["pipe"] = pipe
    GLib.timeout_add_seconds(1, second)
    GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, signal.SIGUSR1, picture)
    GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, signal.SIGTERM, lambda: (tell("told to end"), loop.quit()))


def size():
    if not state["last"]:
        return None
    caps = state["last"].get_caps().get_structure(0)
    return caps.get_value("width"), caps.get_value("height")


def second():
    tell("frames", frames=state["frames"], size=size())
    state["frames"] = 0
    return True


def picture():
    if state["last"]:
        width, height = size()
        buffer = state["last"].get_buffer()
        data = buffer.extract_dup(0, buffer.get_size())
        row = len(data) // height
        with open(log + ".new", "wb") as file:
            file.write(b"P6 %d %d 255\n" % (width, height))
            for y in range(height):
                file.write(data[y * row:y * row + width * 3])
        os.rename(log + ".new", log + ".ppm")
    return True


GLib.idle_add(begin)
loop.run()
tell("over")
