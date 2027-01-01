/* Nova in Firefox's own pages: the new tab, settings, add-ons. What
   firefox-chrome.css.tpl says of the colours holds here too.

   Only pages named here: a website's empty frames are about: pages as well,
   and a warning (about:blocked) or a private window has colours that say so. */
@-moz-document regexp("about:(about|addons|certerror|certificate|config|downloads|firefoxview|home|httpsonlyerror|keyboard|logins|memory|neterror|newtab|performance|policies|preferences|processes|profiles|protections|sessionrestore|settings|support|tabcrashed|telemetry|unloads|welcomeback)([?#/].*)?") {
  /* Not the new tab of a theme chosen in Firefox, which has its own. */
  :root:where(:not([lwt-newtab])) {
    --nova-background: -moz-dialog;
    --nova-foreground: -moz-dialogtext;
    --nova-accent: SelectedItem;
    --nova-on-accent: SelectedItemText;
    /* Not LinkText, which in a page is Firefox's own blue. */
    --nova-link: SelectedItem;

    --nova-raised: color-mix(in srgb, var(--nova-background), var(--nova-foreground) 5%);

    --background-color-canvas: var(--nova-background) !important;
    --background-color-box: var(--nova-raised) !important;
    --newtab-background-color: var(--nova-background) !important;
    --newtab-background-color-secondary: var(--nova-raised) !important;
    --text-color: var(--nova-foreground) !important;
    --color-accent-primary: var(--nova-accent) !important;
    --color-accent-primary-hover: color-mix(in srgb, var(--nova-accent), var(--nova-foreground) 12%) !important;
    --color-accent-primary-active: color-mix(in srgb, var(--nova-accent), var(--nova-foreground) 22%) !important;
    --button-text-color: var(--nova-foreground) !important;
    --button-text-color-primary: var(--nova-on-accent) !important;
    --link-color: var(--nova-link) !important;
    --focus-outline-color: var(--nova-link) !important;
  }
  @media (-moz-gtk-theme-family: adwaita) and (prefers-color-scheme: {{ mode }}) {
    :root:where(:not([lwt-newtab])) {
      --nova-background: {{ background }};
      --nova-foreground: {{ foreground }};
      --nova-accent: {{ accent }};
      --nova-on-accent: {{ legible background accent 4.5 }};
      --nova-link: {{ legible accent background 4.5 }};
    }
  }
}
