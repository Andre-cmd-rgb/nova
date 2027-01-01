/* The palette for libadwaita, and for GTK 4 without it. GTK reads this as an
   app starts, and again when the desktop goes from dark to light or back. An
   app that is dark in a light theme, by its own choice, stays libadwaita's. */
@media (prefers-color-scheme: {{ mode }}) {
  :root {
    --accent-bg-color: {{ accent }};
    --accent-fg-color: {{ on accent }};
    --accent-color: {{ legible accent background 4.5 }};

    --destructive-bg-color: {{ red }};
    --destructive-fg-color: {{ on red }};
    --destructive-color: {{ legible red background 4.5 }};
    --success-bg-color: {{ green }};
    --success-fg-color: {{ on green }};
    --success-color: {{ legible green background 4.5 }};
    --warning-bg-color: {{ yellow }};
    --warning-fg-color: {{ on yellow }};
    --warning-color: {{ legible yellow background 4.5 }};
    --error-bg-color: {{ red }};
    --error-fg-color: {{ on red }};
    --error-color: {{ legible red background 4.5 }};

    --window-bg-color: {{ background }};
    --window-fg-color: {{ foreground }};
    --view-bg-color: {{ background }};
    --view-fg-color: {{ foreground }};

    --headerbar-bg-color: {{ background }};
    --headerbar-fg-color: {{ foreground }};
    --headerbar-border-color: {{ foreground }};
    --headerbar-backdrop-color: {{ background }};
    --headerbar-shade-color: rgba({{ dark_background_rgb }}, 0.6);
    --headerbar-darker-shade-color: rgba({{ darker_background_rgb }}, 0.8);

    --sidebar-bg-color: {{ dark_background }};
    --sidebar-fg-color: {{ foreground }};
    --sidebar-backdrop-color: {{ dark_background }};
    --sidebar-border-color: {{ mix dark_background foreground 12% }};
    --sidebar-shade-color: rgba({{ darker_background_rgb }}, 0.4);
    --secondary-sidebar-bg-color: {{ dark_background }};
    --secondary-sidebar-fg-color: {{ foreground }};
    --secondary-sidebar-backdrop-color: {{ dark_background }};
    --secondary-sidebar-border-color: {{ mix dark_background foreground 12% }};
    --secondary-sidebar-shade-color: rgba({{ darker_background_rgb }}, 0.4);

    --card-bg-color: {{ mix background foreground 4% }};
    --card-fg-color: {{ foreground }};
    --card-shade-color: {{ mix background foreground 10% }};
    --thumbnail-bg-color: {{ mix background foreground 4% }};
    --thumbnail-fg-color: {{ foreground }};
    --dialog-bg-color: {{ background }};
    --dialog-fg-color: {{ foreground }};
    --popover-bg-color: {{ mix background foreground 4% }};
    --popover-fg-color: {{ foreground }};
    --popover-shade-color: {{ mix background foreground 10% }};

    --active-toggle-bg-color: {{ mix background foreground 12% }};
    --active-toggle-fg-color: {{ foreground }};
    --overview-bg-color: {{ dark_background }};
    --overview-fg-color: {{ foreground }};

    --shade-color: rgba({{ darker_background_rgb }}, 0.4);
    --scrollbar-outline-color: {{ background }};
  }
}
