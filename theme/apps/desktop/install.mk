# The look of other people's apps: what the scripts here share, the session's
# environment for it, GTK's defaults, and btop's start. theme/install.mk puts
# the scripts themselves into theme.d.

DESKTOP_APPS := theme/apps/desktop

INSTALL_TARGETS += install-desktop-apps
SHELL_SOURCES   += $(DESKTOP_APPS)/look.bash $(DESKTOP_APPS)/btop.sh

.PHONY: install-desktop-apps
install-desktop-apps:
	install -Dm644 -t $(DESTDIR)$(NOVA_LIB)/theme.d $(DESKTOP_APPS)/look.bash
	install -Dm755 $(DESKTOP_APPS)/btop.sh $(DESTDIR)$(NOVA_BIN)/btop
	install -Dm644 -t $(DESTDIR)$(NOVA_SHARE) $(DESKTOP_APPS)/apps.env
	install -Dm644 $(DESKTOP_APPS)/dconf.profile $(DESTDIR)$(NOVA_SHARE)/dconf/profile
	install -Dm644 $(DESKTOP_APPS)/dconf.look $(DESTDIR)$(NOVA_SHARE)/dconf/look
	dconf compile $(DESTDIR)$(NOVA_SHARE)/dconf/defaults $(DESKTOP_APPS)/dconf.d
	dconf compile $(DESTDIR)$(NOVA_SHARE)/dconf/locks $(DESKTOP_APPS)/dconf-locks.d
	install -Dm644 -t $(DESTDIR)$(SYSTEMD_USER) $(DESKTOP_APPS)/nova-look.service
	install -d $(DESTDIR)$(SYSTEMD_USER)/nova-session.target.wants
	ln -sf ../nova-look.service $(DESTDIR)$(SYSTEMD_USER)/nova-session.target.wants/nova-look.service
