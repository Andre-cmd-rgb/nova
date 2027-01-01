-- Window and layer rules. Every rule that matches a window applies, in order,
-- so of two that set the same thing the later one wins. A class or a title is
-- matched whole. Hyprland floats dialogs by itself: windows with a parent, or
-- of a fixed size. https://wiki.hypr.land/Configuring/Basics/Window-Rules/

-- The layout decides a window's size, not the program.
nova.window(".*", { suppress_event = "maximize" })

-- What an X11 program drags (an icon, a tab) is a nameless floating window,
-- which must not take the focus mid-drag.
nova.window(
  { class = "^$", title = "^$", xwayland = true, float = true, fullscreen = false, pin = false },
  { no_focus = true }
)

-- Only what floats has a shadow: a tile's would fall on nothing but gaps.
nova.window({ float = false }, { no_shadow = true })

-- Blur costs GPU time for each window that has it: terminals alone, whose
-- background is a little see-through. They carry the terminal tag, which
-- SUPER + C and V, the clipboard history and the emojis go by too: one that is
-- not here is given Ctrl + V, which pastes in no terminal.
nova.window(
  "(Alacritty|kitty|com\\.mitchellh\\.ghostty|foot|org\\.codeberg\\.dnkl\\.foot|(org\\.wezfurlong\\.)?wezterm.*|org\\.nova\\..*|TUI\\..*"
    .. "|org\\.kde\\.(konsole|yakuake)|org\\.gnome\\.(Console|Terminal|Ptyxis)|com\\.system76\\.CosmicTerm"
    .. "|(xfce4-|mate-|deepin-|lx|q)terminal|terminator)",
  { tag = "+terminal" }
)
nova.window(".*", { no_blur = true })
nova.window({ tag = "terminal" }, { no_blur = false })

-- SUPER + BACKSPACE tags a window so.
nova.window({ tag = "see-through" }, { opacity = "0.85 0.85" })

-- ------------------------------------------------- what floats, and where

-- A window that names no app floats in the middle, at the size it asks for:
-- most often a dialog shown before the app has named itself (Chrome's terms).
nova.window({ class = "^$", xwayland = false }, { float = true, center = true })

-- The shell's own (Settings, the Calendar, Quick Look, the file picker...), at
-- the size they ask for.
nova.window("org\\.quickshell", { float = true, center = true })
-- The welcome stays in sight while the keys it teaches are tried.
nova.window({ class = "org\\.quickshell", title = "Welcome to Nova" }, { pin = true })

-- Small tools and viewers, in the middle at 876x600, or most of a small screen.
-- Not what shows documents: a PDF is read beside the notes taken of it.
nova.window({ tag = "floating-window" }, {
  float = true,
  center = true,
  size = { "(min(876, monitor_w*0.94))", "(min(600, monitor_h*0.86))" },
})
for _, class in ipairs({
  "org\\.nova\\.(btop|terminal|bash)", "org\\.codeberg\\.dnkl\\.foot", "TUI\\.float",
  "imv|mpv|org\\.gnome\\.(Loupe|FileRoller|font-viewer|Characters|baobab|DiskUtility)",
  "org\\.kde\\.(gwenview|ark|haruna|kcharselect|partitionmanager)",
  "(org\\.pulseaudio\\.)?pavucontrol|nm-connection-editor|\\.?blueman-manager(-wrapped)?|system-config-printer",
  -- Every window of a portal is a dialog: a file, a screen to share, a permission.
  "xdg-desktop-portal-(gtk|gnome|kde)|org\\.freedesktop\\.impl\\.portal\\.desktop\\.kde",
}) do
  nova.window("(" .. class .. ")", { tag = "+floating-window" })
end
nova.window({
  class = "(sublime_text|DesktopEditors|org\\.gnome\\.Nautilus|org\\.kde\\..*)",
  title = "(Open.*Files?|Open [Ff]older.*|Save.*Files?|Save.*As|Save|All Files|.*wants to (open|save).*|[Cc]hoose.*)",
}, { tag = "+floating-window" })
-- LibreOffice's file dialogs are its own, and ask for a size that covers the bar.
nova.window({ class = "(soffice|libreoffice-.*)", title = "(Open|Save As|Save a Copy|Export|Insert Image)" }, { tag = "+floating-window" })

-- Dialogs that size themselves. soffice is LibreOffice's before there is a
-- document: which columns a table in a text file has.
nova.window(
  "(org\\.gnome\\.Calculator|org\\.kde\\.(kcalc|polkit-kde-authentication-agent-1)|polkit-gnome-.*|zenity|yad|hyprland-(share-picker|dialog)|Share|soffice)",
  { float = true, center = true }
)
-- CachyOS's own welcome, which it starts with every session.
nova.window("(org\\.cachyos\\.|cachyos-)hello", { float = true, center = true })
nova.window("localsend(_app)?", { float = true, center = true, size = { 1100, 700 } })

-- Picture-in-picture: small, on every workspace, at the top right. Google
-- Meet's is titled after the meeting, and goes to the bottom right.
local function pip(match, y)
  nova.window(match, {
    float = true,
    pin = true,
    size = { 600, 338 },
    keep_aspect_ratio = true,
    border_size = 0,
    move = { "(monitor_w-window_w-40)", y },
  })
end
pip({ title = "(Picture.?in.?[Pp]icture)" }, "(monitor_h*0.04)")
pip({ class = "((google-)?[cC]hrom(e|ium)|[bB]rave-browser|[mM]icrosoft-edge|[vV]ivaldi-stable|helium)", title = "Meet - .+" },
  "(monitor_h-window_h-40)")

-- The "… is sharing your screen" bar a browser opens goes out of sight: that
-- alone, never a page whose title says something like it.
nova.window({ title = ".+ is sharing (your screen|a window|a( .+)? tab)( with audio)?\\.?" }, { workspace = "special silent" })

nova.window("steam", { float = true })
nova.window({ class = "steam", title = "Steam" }, { center = true, size = { 1100, 700 } })
nova.window({ class = "steam", title = "Friends List" }, { size = { 460, 800 } })

-- ------------------------------------------------------------------ games

-- Steam's (steam_app_<id>), Windows programs under Wine or Proton
-- (<name>.exe), and the rest by name: an X11 window cannot say that it is a
-- game, which is what variable refresh goes by (behavior.lua).
nova.window("(steam_app_[0-9]+|.+\\.exe|Minecraft.*|gamescope|retroarch|com\\.libretro\\.RetroArch)", { content = "game" })
-- The screen stays on for one, and for Steam's own full screen.
nova.window({ content = "game" }, { idle_inhibit = "fullscreen" })
nova.window("(steam|steam_app_[0-9]+|.+\\.exe)", { idle_inhibit = "fullscreen" })

-- Yours to use: a window tagged noidle keeps the screen on while it is open.
nova.window({ tag = "noidle" }, { idle_inhibit = "always" })

-- ----------------------------------------------------------------- layers

-- The menus and the region picker show at once. Panels, toasts and the volume
-- display move themselves. The bar fades, as a window takes the full screen.
hl.layer_rule({
  match = { namespace = "(nova-(bar-shade|menu|image-picker|emojis|clipboard|keyboard-panel|notifications|osd|capture|capture-corner)|selection)" },
  no_anim = true,
  animation = "none",
})
-- A question asked while the screen is shared (plugins/prompts): who watches
-- sees black until it is answered, not what is asked or typed.
hl.layer_rule({ match = { namespace = "nova-(prompts|polkit)-unseen" }, no_screen_share = true })
