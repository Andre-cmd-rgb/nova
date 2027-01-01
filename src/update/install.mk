# nova update: the look at what waits, the update itself, and the session's
# move onto what was installed.

INSTALL_TARGETS += install-update
SHELL_SOURCES   += $(wildcard src/update/nova-*)

.PHONY: install-update
install-update:
	install -Dm755 -t $(DESTDIR)$(NOVA_BIN) src/update/nova-update src/update/nova-update-check src/update/nova-update-run src/update/nova-update-restart-needed src/update/nova-in-snapshot src/update/nova-update-lists-whole
	install -Dm755 -t $(DESTDIR)$(NOVA_LIB) src/update/nova-update-system src/update/nova-update-after src/update/nova-snapshots src/update/nova-leave-snapshot
	install -Dm644 -t $(DESTDIR)$(PREFIX)/share/polkit-1/actions src/update/org.nova.update.policy src/update/org.nova.leave-snapshot.policy
	install -Dm644 -t $(DESTDIR)$(SYSTEMD_USER) src/update/units/*
	install -d $(DESTDIR)$(SYSTEMD_USER)/nova-session.target.wants
	ln -sf -t $(DESTDIR)$(SYSTEMD_USER)/nova-session.target.wants ../nova-update-check.timer ../nova-update-after.path ../nova-update-unfinished.service ../nova-snapshots.service ../nova-one-updater.service
