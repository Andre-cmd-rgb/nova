# foot in Nova's look. To change something, make ~/.config/foot/foot.ini with
#   include=~/.local/state/nova/look/etc/foot/foot.ini
# first, and your own lines below it.
[main]
font=monospace:size=@size@
pad=14x14
initial-color-theme={{ mode }}

[scrollback]
lines=10000
multiplier=7.0

[key-bindings]
clipboard-copy=Control+Insert Control+Shift+c XF86Copy
clipboard-paste=Shift+Insert Control+Shift+v XF86Paste
primary-paste=none

[colors-{{ mode }}]
background={{ background_strip }}
foreground={{ foreground_strip }}
# A little see-through over a blur, which foot has to ask for. Only where a
# cell has the background's colour, color0 too: text stays solid.
alpha=0.85
alpha-mode=matching
blur=yes

regular0={{ color0_strip }}
regular1={{ color1_strip }}
regular2={{ color2_strip }}
regular3={{ color3_strip }}
regular4={{ color4_strip }}
regular5={{ color5_strip }}
regular6={{ color6_strip }}
regular7={{ color7_strip }}
bright0={{ color8_strip }}
bright1={{ color9_strip }}
bright2={{ color10_strip }}
bright3={{ color11_strip }}
bright4={{ color12_strip }}
bright5={{ color13_strip }}
bright6={{ color14_strip }}
bright7={{ color15_strip }}

selection-background={{ selection_background_strip }}
selection-foreground={{ selection_foreground_strip }}
cursor={{ background_strip }} {{ cursor_strip }}
urls={{ accent_strip }}
jump-labels={{ background_strip }} {{ accent_strip }}
search-box-match={{ foreground_strip }} {{ lighter_background_strip }}
search-box-no-match={{ background_strip }} {{ red_strip }}
