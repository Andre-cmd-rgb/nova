# Alacritty in Nova's look. Your own ~/.config/alacritty/alacritty.toml wins
# over this.
[window]
decorations = "None"
opacity = 0.85
blur = true
padding = { x = 14, y = 14 }

[font]
size = @size@
normal = { family = "monospace" }

[scrolling]
history = 10000

[colors.primary]
background = "{{ background }}"
foreground = "{{ foreground }}"

[colors.cursor]
text = "{{ background }}"
cursor = "{{ cursor }}"

[colors.selection]
text = "{{ selection_foreground }}"
background = "{{ selection_background }}"

[colors.search]
matches = { foreground = "{{ foreground }}", background = "{{ lighter_background }}" }
focused_match = { foreground = "{{ background }}", background = "{{ accent }}" }

[colors.hints]
start = { foreground = "{{ background }}", background = "{{ accent }}" }
end = { foreground = "{{ accent }}", background = "{{ lighter_background }}" }

[colors.normal]
black = "{{ color0 }}"
red = "{{ color1 }}"
green = "{{ color2 }}"
yellow = "{{ color3 }}"
blue = "{{ color4 }}"
magenta = "{{ color5 }}"
cyan = "{{ color6 }}"
white = "{{ color7 }}"

[colors.bright]
black = "{{ color8 }}"
red = "{{ color9 }}"
green = "{{ color10 }}"
yellow = "{{ color11 }}"
blue = "{{ color12 }}"
magenta = "{{ color13 }}"
cyan = "{{ color14 }}"
white = "{{ color15 }}"
