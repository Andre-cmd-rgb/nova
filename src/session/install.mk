# nova-sessiond: what the session watches for as long as it runs, in one
# small process (src/session/daemon). The same program is nova-share-picker,
# what an app may show of the screen, which xdg-desktop-portal-hyprland runs
# as xdph.conf says (found through XDG_CONFIG_DIRS, which Nova's session sets),
# and nova-file-picker, the file picker for Nova's own programs.
#
# nova-launch, which starts every app in a scope of its own, and nova-xwayland,
# which is Xwayland on the session's PATH and waits for the first X11 app, are
# programs of their own beside it.

SESSIOND_SRC := src/session

INSTALL_TARGETS += install-sessiond

.PHONY: install-sessiond
install-sessiond:
	install -Dm755 $(or $(CARGO_TARGET_DIR),target)/release/nova-sessiond $(DESTDIR)$(NOVA_LIB)/nova-sessiond
	install -Dm644 $(SESSIOND_SRC)/systemd/nova-sessiond.service $(DESTDIR)$(SYSTEMD_USER)/nova-sessiond.service
	install -d $(DESTDIR)$(SYSTEMD_USER)/nova-session.target.wants
	ln -sf ../nova-sessiond.service $(DESTDIR)$(SYSTEMD_USER)/nova-session.target.wants/nova-sessiond.service
	install -d $(DESTDIR)$(NOVA_BIN)
	ln -sf ../nova-sessiond $(DESTDIR)$(NOVA_BIN)/nova-share-picker
	ln -sf ../nova-sessiond $(DESTDIR)$(NOVA_BIN)/nova-file-picker
	install -Dm755 $(or $(CARGO_TARGET_DIR),target)/release/nova-launch $(DESTDIR)$(NOVA_BIN)/nova-launch
	install -Dm755 $(or $(CARGO_TARGET_DIR),target)/release/nova-xwayland $(DESTDIR)$(NOVA_BIN)/Xwayland
	install -Dm644 $(SESSIOND_SRC)/xdph.conf $(DESTDIR)$(NOVA_SHARE)/xdg/hypr/xdph.conf
