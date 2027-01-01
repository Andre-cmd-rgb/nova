# The apps files open in, in Nova alone: nova-mimeapps.list, the entry of what
# opens an app from a website (nova-open-download), what goes with the list
# (mimeapps.list, which nova-look.service shows the session), the one setting
# of another app's that Nova's sessions have different, and mpv's start. And the
# terminal programs open in, in the other desktops: the same as without Nova.

INSTALL_TARGETS += install-mime
SHELL_SOURCES   += data/mime/mpv.sh

.PHONY: install-mime
install-mime:
	install -Dm644 -t $(DESTDIR)$(PREFIX)/share/applications data/mime/nova-mimeapps.list data/mime/nova-open-download.desktop
	install -Dm644 -t $(DESTDIR)$(NOVA_SHARE) data/mime/mimeapps.list
	install -Dm644 -t $(DESTDIR)$(PREFIX)/share/glib-2.0/schemas data/mime/90_nova.gschema.override
	install -Dm755 data/mime/mpv.sh $(DESTDIR)$(NOVA_BIN)/mpv
	install -Dm644 -t $(DESTDIR)$(NOVA_SHARE)/mpv data/mime/song.conf
	for desktop in kde gnome x-cinnamon xfce mate; do \
	  install -Dm644 data/mime/xdg-terminals.list $(DESTDIR)$(PREFIX)/share/xdg-terminal-exec/$$desktop-xdg-terminals.list; \
	done
