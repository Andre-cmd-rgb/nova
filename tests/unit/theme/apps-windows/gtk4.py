"""A window of every control libadwaita apps are made of."""
import gi

gi.require_version("Adw", "1")
from gi.repository import Adw, GLib, Gtk


def sidebar():
    rows = Gtk.ListBox(css_classes=["navigation-sidebar"])
    for icon, name in [("user-home", "Home"), ("folder-documents", "Documents"), ("folder-download", "Downloads"), ("user-trash", "Trash")]:
        row = Gtk.Box(spacing=12)
        row.append(Gtk.Image(icon_name=icon + "-symbolic"))
        row.append(Gtk.Label(label=name))
        rows.append(row)
    rows.select_row(rows.get_row_at_index(0))
    return rows


def folders():
    grid = Gtk.FlowBox(selection_mode=Gtk.SelectionMode.NONE, max_children_per_line=6)
    for icon in ["folder", "folder-documents", "folder-pictures", "user-home", "text-x-generic", "org.gnome.Nautilus"]:
        grid.append(Gtk.Image(icon_name=icon, pixel_size=48))
    return grid


def controls():
    group = Adw.PreferencesGroup(title="Controls")
    group.add(Adw.SwitchRow(title="Switch", subtitle="A row with a subtitle", active=True))
    group.add(Adw.SwitchRow(title="Switched off"))
    group.add(Adw.ComboRow(title="Choice", model=Gtk.StringList.new(["First", "Second"])))
    group.add(Adw.EntryRow(title="Entry", text="Some text"))
    slider = Gtk.Scale.new_with_range(Gtk.Orientation.HORIZONTAL, 0, 100, 1)
    slider.set_value(60)
    buttons = Gtk.Box(spacing=8)
    for label, style in [("Button", None), ("Suggested", "suggested-action"), ("Delete", "destructive-action"), ("Flat", "flat")]:
        buttons.append(Gtk.Button(label=label, css_classes=[style] if style else []))
    checks = Gtk.Box(spacing=8)
    checks.append(Gtk.CheckButton(label="Check", active=True))
    checks.append(Gtk.CheckButton(label="Unchecked"))
    checks.append(Gtk.Label(label="<a href='https://example.org'>A link</a>", use_markup=True))
    checks.append(Gtk.Spinner(spinning=True))
    page = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=16, margin_top=16, margin_start=16, margin_end=16)
    for part in [folders(), group, slider, Gtk.ProgressBar(fraction=0.4), buttons, checks]:
        page.append(part)
    return page


def start(app):
    bar = Adw.HeaderBar()
    bar.pack_end(Gtk.MenuButton(icon_name="open-menu-symbolic"))
    bar.pack_start(Gtk.Button(icon_name="go-previous-symbolic"))
    content = Adw.ToolbarView(content=Gtk.ScrolledWindow(child=controls()))
    content.add_top_bar(bar)
    side = Adw.ToolbarView(content=sidebar())
    side.add_top_bar(Adw.HeaderBar(title_widget=Adw.WindowTitle(title="GTK 4")))
    split = Adw.NavigationSplitView(
        sidebar=Adw.NavigationPage(title="GTK 4", child=side), content=Adw.NavigationPage(title="libadwaita", child=content)
    )
    Adw.ApplicationWindow(application=app, content=split, title="gtk4").present()


GLib.set_prgname("gtk4")
app = Adw.Application(application_id="org.nova.test.gtk4")
app.connect("activate", start)
app.run()
