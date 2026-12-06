-- Window and layer rules. Hyprland applies every rule that matches a window,
-- in order, so where two set the same thing the later one wins: keep the
-- order. https://wiki.hypr.land/Configuring/Basics/Window-Rules/

-- No program maximizes itself; the layout decides a window's size.
nova.window(".*", { suppress_event = "maximize" })

-- Every window starts a little see-through while not focused, a terminal
-- while focused too (the rules at the end). A rule below that takes the tag
-- off a window keeps it opaque, or gives it its own.
nova.window(".*", { tag = "+default-opacity" })

-- What an X11 program drags (an icon, a tab) is a nameless floating window,
-- which must not take the focus mid-drag.
nova.window(
  { class = "^$", title = "^$", xwayland = true, float = true, fullscreen = false, pin = false },
  { no_focus = true }
)

-- A window that names no app floats in the middle of the screen, at the size
-- it asks for: most often a dialog an app shows before it has named itself,
-- such as Chrome's terms of service the first time it starts. It holds for
-- every native window with no app ID, a game or a tool drawn with GLFW,
-- winit or Bevy that names none too: the title cannot narrow it, Chrome's
-- being in the language of the system.
nova.window({ class = "^$", xwayland = false }, { float = true, center = true })

-- Browsers are opaque while focused. Their dialogs float, as every app's do
-- (a window with a parent, or of a fixed size).
nova.window(
  "((google-)?[cC]hrom(e|ium)|[bB]rave-browser|[mM]icrosoft-edge|Vivaldi-stable|helium)",
  { tag = "+chromium-based-browser" }
)
nova.window("([fF]irefox|zen|librewolf)", { tag = "+firefox-based-browser" })
nova.window({ tag = "chromium-based-browser" }, { tag = "-default-opacity", opacity = "1.0 0.985" })
nova.window({ tag = "firefox-based-browser" }, { tag = "-default-opacity", opacity = "1.0 0.985" })
-- YouTube and Zoom installed as web apps are video, and fully opaque.
local video_web_apps = "(^.+-youtube\\.com__.*$|^.+-app\\.zoom\\.us__wc_home.*$)"
nova.window(video_web_apps, { tag = "-chromium-based-browser" })
nova.window(video_web_apps, { tag = "-default-opacity" })
-- The "… is sharing your screen" bar a browser opens goes out of sight.
nova.window({ title = ".*is sharing.*" }, { workspace = "special silent" })

nova.window("(Share|localsend)", { float = true, center = true })
nova.window("localsend", { size = { 1100, 700 } })

-- The shell's bar, menus and pickers appear at once, without the fade layers
-- get. Panels fade themselves, and skip it when one hands over to another.
hl.layer_rule({ match = { namespace = "nova-bar" }, no_anim = true, animation = "none" })
hl.layer_rule({ match = { namespace = "nova-bar-shade" }, no_anim = true, animation = "none" })
hl.layer_rule({
  match = { namespace = "^(nova-menu|nova-image-picker|nova-emojis|nova-clipboard|nova-keyboard-panel)$" },
  no_anim = true,
  animation = "none",
})
-- The shell's windows (Settings, the Calendar, the Calculator, the welcome,
-- the App Center, Quick Look, which sizes its window to what it shows, and
-- the file picker apps get, titled as the app asks) float in the middle of
-- the screen at the size they ask for, opaque: they draw in the theme's own
-- background, and text behind would show through.
nova.window({ class = "^org\\.quickshell$" }, { float = true, center = true, tag = "-default-opacity" })

-- Picture-in-picture: a small opaque window at the top right, on every
-- workspace. Google Meet's is titled after the meeting, and goes bottom right.
nova.window({ title = "(Picture.?in.?[Pp]icture)" }, { tag = "+pip" })
local function pip(match, move)
  nova.window(match, {
    tag = "-default-opacity",
    float = true,
    pin = true,
    size = { 600, 338 },
    keep_aspect_ratio = true,
    border_size = 0,
    opacity = "1 1",
    move = move,
  })
end
pip({ tag = "pip" }, { "(monitor_w-window_w-40)", "(monitor_h*0.04)" })
pip({ tag = "chromium-based-browser", title = "^Meet - .+" }, { "(monitor_w-window_w-40)", "(monitor_h-window_h-40)" })

nova.window("qemu", { tag = "-default-opacity", opacity = "1 1" })

-- The screenshot region picker (slurp) shows at once.
hl.layer_rule({ match = { namespace = "selection" }, no_anim = true, animation = "none" })

nova.window("steam", { float = true, idle_inhibit = "fullscreen" })
nova.window({ class = "steam", title = "Steam" }, { center = true, size = { 1100, 700 } })
nova.window("steam.*", { tag = "-default-opacity", opacity = "1 1" })
nova.window({ class = "steam", title = "Friends List" }, { size = { 460, 800 } })

-- Windows tagged floating-window float in the middle of the screen at 875x600,
-- or at most of a small screen (a 1024x600 panel).
nova.window({ tag = "floating-window" }, {
  float = true,
  center = true,
  size = { "(min(875, monitor_w*0.94))", "(min(600, monitor_h*0.86))" },
})
nova.window(
  "(org.nova.btop|org.nova.terminal|org.nova.bash|org.codeberg.dnkl.foot|org.gnome.Evince|TUI.float|imv|mpv|org.gnome.Loupe)",
  { tag = "+floating-window" }
)
-- Every window of the GTK portal is a dialog: a file picker, a screen to
-- share, a permission to give.
nova.window("xdg-desktop-portal-gtk", { tag = "+floating-window" })
nova.window({
  class = "(sublime_text|DesktopEditors|org.gnome.Nautilus)",
  title = "^(Open.*Files?|Open [Ff]older.*|Save.*Files?|Save.*As|Save|All Files|.*wants to (open|save).*|[Cc]hoose.*)",
}, { tag = "+floating-window" })

-- Video, images and recording are never see-through.
nova.window(
  "^(zoom|vlc|mpv|org.kde.kdenlive|com.obsproject.Studio|com.github.PintaProject.Pinta|imv|org.gnome.Loupe)$",
  { tag = "-default-opacity", opacity = "1 1" }
)

-- Games are never see-through, and keep the screen on while fullscreen. A
-- see-through window is blended over what is behind it on every frame; an
-- opaque fullscreen one can go to the display as it is (direct scanout). By
-- what a game says it is (the content-type protocol: gamescope and SDL's
-- games say "game"), and by name where it says nothing: Steam's games
-- (steam_app_<id>), Windows programs under Wine or Proton (<name>.exe),
-- Minecraft, gamescope, RetroArch.
local game = { tag = "-default-opacity", opacity = "1 1", idle_inhibit = "fullscreen" }
nova.window({ content = "game" }, game)
nova.window("(steam_app_[0-9]+|.+\\.exe|Minecraft.*|gamescope|retroarch|com\\.libretro\\.RetroArch)", game)

-- A window popped out (SUPER + O) keeps round corners when the others are
-- square (looknfeel.lua, or no gaps), to tell it apart.
nova.window({ tag = "pop" }, { rounding = 8 })

-- Tag a window noidle, in rules of your own, and the screen stays on while
-- it is open.
nova.window({ tag = "noidle" }, { idle_inhibit = "always" })

-- Terminals, Nova's own windows among them, carry the terminal tag, which
-- SUPER + C and SUPER + V go by (keys/clipboard.lua) and themes can style.
-- A class is matched in full, so foot's other app ID is spelled out.
nova.window(
  "(Alacritty|kitty|com.mitchellh.ghostty|foot|org\\.codeberg\\.dnkl\\.foot|wezterm|org\\.nova\\..*|TUI\\..*)",
  { tag = "+terminal" }
)

-- Whatever still has the tag is opaque while focused and a little
-- see-through while not (0.96). A window that is see-through hides nothing:
-- Hyprland draws the wallpaper and every window under it again in each frame
-- it redraws, and blends it over them; an opaque one lets it skip what it
-- covers (docs/performance.md, "Window opacity").
nova.window({ tag = "default-opacity" }, { opacity = "1.0 0.96" })
-- Terminals keep a little of it while focused too (0.985), over their blur,
-- which Hyprland draws in place of what is under them anyway.
nova.window({ tag = "terminal" }, { opacity = "0.985 0.96" })

-- Blur behind terminals, and behind nothing else:
-- every window is a little see-through while not focused, and blur behind
-- each would cost GPU work for all of them, for a difference too faint to
-- see. A terminal asks for its blur too (blur=yes in the theme's foot.ini),
-- without which Hyprland draws none behind it.
nova.window(".*", { no_blur = true })
nova.window({ tag = "terminal" }, { no_blur = false })
