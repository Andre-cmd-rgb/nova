# Kitty in Nova's look. Your own ~/.config/kitty/kitty.conf wins over this.
font_family monospace
font_size @size@
window_padding_width 10
background_opacity 0.85
background_blur 1
# Else dim text is too faint to read on a light theme.
dim_opacity 0.7
hide_window_decorations yes
enable_audio_bell no
scrollback_lines 10000
confirm_os_window_close 0
tab_bar_edge top
tab_bar_style powerline
tab_powerline_style round

background {{ background }}
foreground {{ foreground }}
cursor {{ cursor }}
cursor_text_color {{ background }}
selection_background {{ selection_background }}
selection_foreground {{ selection_foreground }}
url_color {{ accent }}
active_border_color {{ accent }}
inactive_border_color {{ lighter_background }}
active_tab_background {{ accent }}
active_tab_foreground {{ background }}
inactive_tab_background {{ lighter_background }}
inactive_tab_foreground {{ light_foreground }}
tab_bar_background none

color0 {{ color0 }}
color1 {{ color1 }}
color2 {{ color2 }}
color3 {{ color3 }}
color4 {{ color4 }}
color5 {{ color5 }}
color6 {{ color6 }}
color7 {{ color7 }}
color8 {{ color8 }}
color9 {{ color9 }}
color10 {{ color10 }}
color11 {{ color11 }}
color12 {{ color12 }}
color13 {{ color13 }}
color14 {{ color14 }}
color15 {{ color15 }}
