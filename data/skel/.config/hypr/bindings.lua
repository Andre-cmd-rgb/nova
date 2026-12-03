-- Your key bindings. SUPER + K searches every binding Nova sets, and
-- Settings → Keyboard Shortcuts changes Nova's (kept in shortcuts.lua, here
-- beside this file). What you bind here comes after Nova's: on keys Nova
-- already uses, both run, so unbind Nova's first (hl.unbind) to replace it.

-- A new binding:
-- nova.bind("SUPER + SHIFT + R", "SSH", "foot -e ssh my-server")

-- Change one of Nova's: unbind it first, then bind the key again.
-- hl.unbind("SUPER + SPACE")
-- nova.bind("SUPER + SPACE", "Nova menu", "nova-menu toggle root")

-- Remove one without replacing it:
-- hl.unbind("SUPER + SHIFT + B")
