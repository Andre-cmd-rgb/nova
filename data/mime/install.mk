# The apps files open in, in Nova alone: nova-mimeapps.list, what goes with it
# (mimeapps.list, which nova-look.service shows the session), and the one
# setting of another app's that Nova's sessions have different.

INSTALL_TARGETS += install-mime

.PHONY: install-mime
install-mime:
	install -Dm644 -t $(DESTDIR)$(PREFIX)/share/applications data/mime/nova-mimeapps.list
	install -Dm644 -t $(DESTDIR)$(NOVA_SHARE) data/mime/mimeapps.list
	install -Dm644 -t $(DESTDIR)$(PREFIX)/share/glib-2.0/schemas data/mime/90_nova.gschema.override
