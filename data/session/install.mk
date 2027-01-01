# The Nova session: what the login screen starts, its environment, portals and
# units; and the parts of the lock, the keyring and Nova's own login screen
# that live here. Those come and go with their areas: what is there is
# installed.

SESSION_SRC := data/session

INSTALL_TARGETS += install-session
SHELL_SOURCES   += $(wildcard $(SESSION_SRC)/bin/*) packaging/nova/nova.install

# What CachyOS starts in every desktop and Nova does itself, by the names
# systemd gives it: Cachy-Update's icon and its daily notification (nova
# update, with its count in the bar), CachyOS's welcome (Nova's), and what
# limine-snapper-sync says of snapshots (nova-snapshots).
NOT_IN_NOVA := 'app-arch\x2dupdate\x2dtray@autostart.service' arch-update.service \
  'app-cachyos\x2dhello@autostart.service' \
  'app-limine\x2drestore\x2dnotify@autostart.service' 'app-limine\x2dsnapper\x2dnotify@autostart.service'

# $(call put,<mode>,<folder>,<files>)
put = $(if $(wildcard $(3)),install -Dm$(1) -t $(DESTDIR)$(2) $(wildcard $(3)))

# $(call put-user-units,<units>): each also hung from what its WantedBy= says,
# for every user, as nothing of Nova's is enabled in a home.
define put-user-units
	$(call put,644,$(SYSTEMD_USER),$(1))
	for unit in $(wildcard $(1)); do \
	  for target in $$(sed -n 's/^WantedBy=//p' "$$unit"); do \
	    install -d "$(DESTDIR)$(SYSTEMD_USER)/$$target.wants"; \
	    ln -sf "../$${unit##*/}" "$(DESTDIR)$(SYSTEMD_USER)/$$target.wants/"; \
	  done; \
	done
endef

.PHONY: install-session
install-session:
	install -Dm644 -t $(DESTDIR)$(PREFIX)/share/wayland-sessions $(SESSION_SRC)/nova.desktop
	install -Dm644 -t $(DESTDIR)$(PREFIX)/share/uwsm $(SESSION_SRC)/uwsm/env-nova
	install -Dm644 $(SESSION_SRC)/tmpfiles.conf $(DESTDIR)$(PREFIX)/lib/tmpfiles.d/nova.conf
	install -Dm644 -t $(DESTDIR)$(PREFIX)/share/xdg-desktop-portal $(SESSION_SRC)/portals/nova-portals.conf
	install -Dm644 -t $(DESTDIR)$(PREFIX)/share/xdg-desktop-portal/portals $(SESSION_SRC)/portals/nova.portal
	install -Dm644 -t $(DESTDIR)$(PREFIX)/share/dbus-1/services $(SESSION_SRC)/dbus/*.service
	$(call put,755,$(NOVA_BIN),$(SESSION_SRC)/bin/*)
	$(call put-user-units,$(SESSION_SRC)/systemd/*)
	for unit in $(NOT_IN_NOVA); do \
	  install -Dm644 $(SESSION_SRC)/not-in-nova.conf "$(DESTDIR)$(SYSTEMD_USER)/$$unit.d/nova.conf"; \
	done
	$(call put,644,$(SYSCONFDIR)/pam.d,$(SESSION_SRC)/pam.d/*)
