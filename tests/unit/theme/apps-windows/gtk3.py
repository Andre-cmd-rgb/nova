"""A window of GTK 3's usual controls."""
import gi

gi.require_version("Gtk", "3.0")
from gi.repository import GLib, Gtk

GLib.set_prgname("gtk3")
window = Gtk.Window(title="gtk3")
window.connect("destroy", Gtk.main_quit)
bar = Gtk.HeaderBar(title="GTK 3", subtitle="adw-gtk3", show_close_button=True)
bar.pack_start(Gtk.Button.new_from_icon_name("go-previous-symbolic", Gtk.IconSize.BUTTON))
bar.pack_end(Gtk.Button.new_from_icon_name("open-menu-symbolic", Gtk.IconSize.BUTTON))
window.set_titlebar(bar)

page = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12, margin=16)
icons = Gtk.Box(spacing=12)
for name in ["folder", "folder-documents", "folder-pictures", "user-home", "text-x-generic", "org.gnome.Nautilus"]:
    icons.add(Gtk.Image(icon_name=name, pixel_size=48))
buttons = Gtk.Box(spacing=8)
for label, style in [("Button", None), ("Suggested", "suggested-action"), ("Delete", "destructive-action")]:
    button = Gtk.Button(label=label)
    if style:
        button.get_style_context().add_class(style)
    if label == "Suggested":
        main = button
    buttons.add(button)
switches = Gtk.Box(spacing=12)
for on in (True, False):
    switches.add(Gtk.Switch(active=on))
switches.add(Gtk.CheckButton(label="Check", active=True))
switches.add(Gtk.RadioButton(label="Radio"))
choice = Gtk.ComboBoxText()
choice.append_text("A choice")
choice.set_active(0)
slider = Gtk.Scale.new_with_range(Gtk.Orientation.HORIZONTAL, 0, 100, 1)
slider.set_value(60)
store = Gtk.ListStore(str, str)
for row in [("Selected", "12 KB"), ("Another", "3 MB"), ("A third", "1 GB")]:
    store.append(row)
tree = Gtk.TreeView(model=store)
for i, title in enumerate(["Name", "Size"]):
    tree.append_column(Gtk.TreeViewColumn(title, Gtk.CellRendererText(), text=i))
tree.get_selection().select_path(0)
tabs = Gtk.Notebook()
tabs.append_page(tree, Gtk.Label(label="Files"))
tabs.append_page(Gtk.Label(label="Nothing"), Gtk.Label(label="Other"))
for part in [icons, buttons, switches, Gtk.Entry(text="Some text"), choice, slider, Gtk.ProgressBar(fraction=0.4), tabs]:
    page.add(part)
window.add(page)
window.show_all()


def check():
    style = main.get_style_context()
    if style.get_color(main.get_state_flags()).to_string() != style.lookup_color("accent_fg_color")[1].to_string():
        print("the main button's text is hard to read", flush=True)


GLib.timeout_add(800, check)
Gtk.main()
