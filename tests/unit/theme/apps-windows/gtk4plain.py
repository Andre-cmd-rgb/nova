"""A window of GTK 4's own controls, as apps without libadwaita have, some of them disabled."""
import gi

gi.require_version("Gtk", "4.0")
from gi.repository import GLib, Gtk


def row(*parts):
    line = Gtk.Box(spacing=8)
    for part in parts:
        line.append(part)
    return line


def start(app):
    styles = [("Button", []), ("Suggested", ["suggested-action"]), ("Delete", ["destructive-action"])]
    buttons = [Gtk.Button(label=label, css_classes=style) for label, style in styles]
    slider = Gtk.Scale.new_with_range(Gtk.Orientation.HORIZONTAL, 0, 100, 1)
    slider.set_value(60)
    rows = Gtk.ListBox()
    for name in ["Selected", "Another"]:
        rows.append(Gtk.Label(label=name, xalign=0))
    rows.select_row(rows.get_row_at_index(0))
    page = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12, margin_top=16, margin_start=16, margin_end=16)
    for part in [
        row(*buttons, Gtk.Button(label="Disabled", sensitive=False)),
        row(Gtk.Switch(active=True), Gtk.Switch(), Gtk.CheckButton(label="Check", active=True), Gtk.CheckButton(label="Off", sensitive=False)),
        Gtk.Entry(text="Some text"),
        Gtk.Entry(text="Disabled text", sensitive=False),
        Gtk.DropDown.new_from_strings(["First", "Second"]),
        slider,
        Gtk.ProgressBar(fraction=0.4),
        rows,
    ]:
        page.append(part)
    window = Gtk.ApplicationWindow(application=app, title="gtk4plain", child=page)
    window.set_titlebar(Gtk.HeaderBar())
    window.present()


GLib.set_prgname("gtk4plain")
app = Gtk.Application(application_id="org.nova.test.gtk4plain")
app.connect("activate", start)
app.run()
