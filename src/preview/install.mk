# Quick Look (docs/using.md): Space on a file in Files. The window is the
# shell's (src/shell/plugins/preview); nova-previewer answers Files on D-Bus
# under the name GNOME Sushi has. Only in Nova's session: nova-quick-look.service
# puts the D-Bus service in the session's own folder as it starts, which comes
# before a Sushi that is installed, and takes it away at its end.

PREVIEW_SRC := src/preview

INSTALL_TARGETS += install-preview

.PHONY: install-preview
install-preview:
	install -Dm755 $(or $(CARGO_TARGET_DIR),target)/release/nova-previewer $(DESTDIR)$(NOVA_LIB)/nova-previewer
	install -Dm644 -t $(DESTDIR)$(NOVA_SHARE)/quick-look $(PREVIEW_SRC)/org.gnome.NautilusPreviewer.service
	install -Dm644 -t $(DESTDIR)$(SYSTEMD_USER) $(PREVIEW_SRC)/nova-quick-look.service
	install -d $(DESTDIR)$(SYSTEMD_USER)/nova-session.target.wants
	ln -sf ../nova-quick-look.service $(DESTDIR)$(SYSTEMD_USER)/nova-session.target.wants/nova-quick-look.service
