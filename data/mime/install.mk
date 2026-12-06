# Which app opens a file nobody has picked one for: photos in Loupe, video and
# music in mpv, text in Text Editor. Beside the data dirs' desktop entries,
# where every user's own choice comes first. And mpv's system-wide settings,
# for the video it opens: decoded on the graphics card (mpv.conf). And two
# apps' defaults (90_nova.gschema.override): Text Editor's, which follows the
# theme's light or dark, and LocalSearch's, which indexes on AC only.
# Tests live in tests/unit/session/mime.bats.

INSTALL_TARGETS += install-mime

.PHONY: install-mime
install-mime:
	install -Dm644 data/mime/mimeapps.list $(DESTDIR)$(PREFIX)/share/applications/mimeapps.list
	install -Dm644 data/mime/90_nova.gschema.override $(DESTDIR)$(PREFIX)/share/glib-2.0/schemas/90_nova.gschema.override
	install -Dm644 data/mime/mpv.conf $(DESTDIR)$(SYSCONFDIR)/mpv/mpv.conf
