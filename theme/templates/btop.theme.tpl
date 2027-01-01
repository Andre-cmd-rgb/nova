# btop in the theme's colours.
#
# Text and frames are the palette's plain text, muted and accent. Each meter
# runs from calm to loud as it fills: load and heat end in red, what is free
# or available stays in the cool colours.

theme[main_bg]="{{ background }}"
theme[main_fg]="{{ foreground }}"
theme[title]="{{ bright_foreground }}"
theme[hi_fg]="{{ accent }}"
theme[selected_bg]="{{ lighter_background }}"
theme[selected_fg]="{{ bright_foreground }}"
theme[inactive_fg]="{{ dark_foreground }}"
theme[graph_text]="{{ muted }}"
theme[meter_bg]="{{ lighter_background }}"
theme[proc_misc]="{{ accent }}"
theme[div_line]="{{ lighter_background }}"

theme[cpu_box]="{{ muted }}"
theme[mem_box]="{{ muted }}"
theme[net_box]="{{ muted }}"
theme[proc_box]="{{ muted }}"

theme[cpu_start]="{{ color2 }}"
theme[cpu_mid]="{{ color3 }}"
theme[cpu_end]="{{ color1 }}"
theme[temp_start]="{{ color6 }}"
theme[temp_mid]="{{ color3 }}"
theme[temp_end]="{{ color1 }}"
theme[process_start]="{{ accent }}"
theme[process_mid]="{{ color3 }}"
theme[process_end]="{{ color1 }}"

theme[used_start]="{{ color3 }}"
theme[used_mid]="{{ legible orange background 4.5 }}"
theme[used_end]="{{ color1 }}"
theme[available_start]="{{ color6 }}"
theme[available_mid]="{{ color4 }}"
theme[available_end]="{{ color4 }}"
theme[cached_start]="{{ color4 }}"
theme[cached_mid]="{{ color5 }}"
theme[cached_end]="{{ color5 }}"
theme[free_start]="{{ color2 }}"
theme[free_mid]="{{ color6 }}"
theme[free_end]="{{ color6 }}"

theme[download_start]="{{ color4 }}"
theme[download_mid]="{{ color6 }}"
theme[download_end]="{{ color14 }}"
theme[upload_start]="{{ color5 }}"
theme[upload_mid]="{{ color1 }}"
theme[upload_end]="{{ color9 }}"
