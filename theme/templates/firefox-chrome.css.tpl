/* Nova in Firefox's window: the theme's colours, and low rows. Firefox reads
   this as it starts, and only in Nova's session (theme/apps/web/firefox).

   The colours are those of Nova's GTK theme, which Firefox follows while it is
   open. A theme chosen in Firefox stays. Every selector here counts as little
   as it can, so that a rule of the person's own in userChrome.css wins. */
:root:where(:not([lwtheme])) {
  /* Not -moz-headerbar, which Firefox reads from the menu bar: it has none in
     this theme. Nor AccentColor, which it swaps with its text when that is the
     darker one: the accent would be the window's own colour. */
  --nova-background: -moz-dialog;
  --nova-foreground: -moz-dialogtext;
  --nova-accent: SelectedItem;
  --nova-on-accent: SelectedItemText;
  --nova-link: LinkText;

  --nova-raised: color-mix(in srgb, var(--nova-background), var(--nova-foreground) 4%);
  --nova-field: color-mix(in srgb, var(--nova-background), var(--nova-foreground) 7%);
  --nova-line: color-mix(in srgb, var(--nova-background), var(--nova-foreground) 13%);
  --nova-chosen: color-mix(in srgb, var(--nova-background), var(--nova-accent) 24%);

  --toolbox-background-color: var(--nova-background) !important;
  --toolbox-background-color-inactive: var(--nova-background) !important;
  --toolbox-text-color: var(--nova-foreground) !important;
  --toolbox-text-color-inactive: var(--nova-foreground) !important;
  --toolbar-background-color: var(--nova-background) !important;
  --toolbar-text-color: var(--nova-foreground) !important;
  --toolbar-field-background-color: var(--nova-field) !important;
  --toolbar-field-background-color-focus: var(--nova-raised) !important;
  --toolbar-field-border-color: transparent !important;
  --toolbar-field-border-color-focus: var(--nova-accent) !important;
  --toolbar-field-text-color: var(--nova-foreground) !important;
  --toolbar-field-text-color-focus: var(--nova-foreground) !important;
  --tab-background-color-selected: var(--nova-line) !important;
  --tab-background-color-hover: var(--nova-field) !important;
  --tab-box-shadow-selected: none !important;
  --tabs-navbar-separator-style: none !important;
  --chrome-content-separator-color: var(--nova-line) !important;
  --sidebar-background-color: var(--nova-background) !important;
  --sidebar-text-color: var(--nova-foreground) !important;
  --sidebar-border-color: var(--nova-line) !important;
  --popup-border-color: var(--nova-line) !important;
  --urlbarview-background-color-selected: var(--nova-chosen) !important;
  --urlbarview-text-color-selected: var(--nova-foreground) !important;
  --urlbarview-text-color-action: var(--nova-link) !important;
  --color-accent-primary: var(--nova-accent) !important;
  --color-accent-primary-hover: color-mix(in srgb, var(--nova-accent), var(--nova-foreground) 12%) !important;
  --color-accent-primary-active: color-mix(in srgb, var(--nova-accent), var(--nova-foreground) 22%) !important;
  --color-accent-primary-selected: var(--nova-accent) !important;
  --color-accent-attention: var(--nova-accent) !important;
  --text-color-accent-primary-selected: var(--nova-on-accent) !important;
  --button-text-color: var(--nova-foreground) !important;
  --button-text-color-primary: var(--nova-on-accent) !important;
  --toolbarbutton-icon-fill-attention: var(--nova-link) !important;
  --focus-outline-color: var(--nova-link) !important;
  --link-color: var(--nova-link) !important;
  --input-background-color: var(--nova-field) !important;
  --input-text-color: var(--nova-foreground) !important;

  /* Menus set these two again, from GTK's own colours for them. */
  &, menupopup {
    --panel-background-color: var(--nova-raised) !important;
    --panel-text-color: var(--nova-foreground) !important;
  }
  menupopup > :is(menu, menuitem)[_moz-menuactive]:not([disabled="true"]) {
    background-color: var(--nova-chosen) !important;
    color: var(--nova-foreground) !important;
  }
}

/* With GTK's stock theme Firefox has colours of its own. There the window has
   Nova's as they were when it opened, until dark turns to light or back. */
@media (-moz-gtk-theme-family: adwaita) and (prefers-color-scheme: {{ mode }}) {
  :root:where(:not([lwtheme])) {
    --nova-background: {{ background }};
    --nova-foreground: {{ foreground }};
    --nova-accent: {{ accent }};
    --nova-on-accent: {{ legible background accent 4.5 }};
    --nova-link: {{ legible accent background 4.5 }};
  }
}

/* Firefox's own compact sizes, unless another density was chosen. */
:root:where(:not([uidensity])) {
  --tab-min-height: 28px !important;
  --tab-margin-block: 4px !important;
  --urlbar-height: max(28px, 1.4em) !important;
  --toolbarbutton-padding-inner: var(--toolbarbutton-padding-inner-compact, 6px) !important;
}

/* Room to drag a window by, where the compositor moves windows. */
.titlebar-spacer:where([type]) { display: none !important; }

/* One row while one tab is open: the tab strip goes, and its New Tab button
   stands before the menu button. Private windows keep the strip, which says
   that they are; so do windows with buttons of their own in it, or with one the
   person put there. All it counts on is asked for by name: a Firefox that is
   built otherwise has its own two rows, never a window without tabs. */
@media not (-moz-gtk-csd-close-button) {
  :root:where(:not([customizing], [privatebrowsingmode="temporary"], [popup-window], [taskbartab]))
    #navigator-toolbox:where(
      :not([tabs-hidden], :has(
        #tabbrowser-arrowscrollbox > .tabbrowser-tab:not([hidden]) ~ .tabbrowser-tab:not([hidden]),
        #tabbrowser-arrowscrollbox > :not(.tabbrowser-tab, #tabbrowser-arrowscrollbox-periphery),
        #pinned-tabs-container > *,
        #TabsToolbar-customization-target > :is(toolbarbutton, toolbaritem):not([hidden], #firefox-view-button,
          #new-tab-button, #alltabs-button, #smartwindow-group-tabs-button, #ai-window-toggle)
      ))
    ):where(
      :has(#TabsToolbar-customization-target > #tabbrowser-tabs #tabbrowser-arrowscrollbox > .tabbrowser-tab:not([hidden]))
    ):where(
      :has(> #nav-bar #PanelUI-button)
    ) {
    --nova-outer: var(--toolbarbutton-padding-outer, 2px);
    --nova-button: calc(16px + 2 * var(--toolbarbutton-padding-inner, 6px) + 2 * var(--nova-outer));
    /* From the window's edge to where the menu button begins. */
    --nova-menu: calc(var(--nova-button) - var(--nova-outer) + 4px);

    flex-flow: row wrap !important;

    > :not(#nav-bar, #TabsToolbar) { flex: 0 0 100% !important; order: 2; }
    > #toolbar-menubar { order: -1; }
    /* More than nothing, or the rows below would fit beside it: the tab strip
       and its margins come to no width. */
    > #nav-bar { flex: 1 1 50% !important; min-width: 0; }
    > #TabsToolbar {
      order: 1;
      z-index: 1;
      max-width: var(--nova-button);
      min-width: var(--nova-button);
      margin-inline: calc(-1 * var(--nova-button) - var(--nova-menu)) var(--nova-menu);
      background: none !important;
      /* Not fainter in an unfocused window: the row it is in now is not. */
      opacity: 1 !important;

      #TabsToolbar-customization-target { align-self: stretch; }
      #TabsToolbar-customization-target > :not(#tabbrowser-tabs, #new-tab-button) { display: none !important; }
      #tabbrowser-tabs { visibility: collapse; max-width: 0; }
      #new-tab-button { display: flex !important; }
    }
    &:has(#TabsToolbar #new-tab-button) #PanelUI-button { margin-inline-start: var(--nova-button); }
  }
}
