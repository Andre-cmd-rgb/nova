# The App Center (docs/apps.md): what its window (the shell's plugins/store)
# stands on. nova-apps-catalog makes the list of apps; nova-apps-job installs,
# updates and removes, with nova-apps-apply as its root half.

APPS_SRC := src/apps

INSTALL_TARGETS += install-apps
SHELL_SOURCES   += $(wildcard $(APPS_SRC)/bin/*)

.PHONY: install-apps
install-apps:
	install -Dm755 $(or $(CARGO_TARGET_DIR),target)/release/nova-apps-catalog $(DESTDIR)$(NOVA_BIN)/nova-apps-catalog
	install -Dm755 -t $(DESTDIR)$(NOVA_BIN) $(filter-out %/nova-apps-apply,$(wildcard $(APPS_SRC)/bin/*))
	install -Dm755 $(APPS_SRC)/bin/nova-apps-apply $(DESTDIR)$(NOVA_LIB)/nova-apps-apply
	install -Dm644 $(APPS_SRC)/polkit/org.nova.apps.policy $(DESTDIR)$(PREFIX)/share/polkit-1/actions/org.nova.apps.policy
	install -Dm644 -t $(DESTDIR)$(NOVA_SHARE)/apps $(APPS_SRC)/data/featured $(APPS_SRC)/data/packages
	install -Dm644 $(APPS_SRC)/data/nova-app-store.desktop $(DESTDIR)$(PREFIX)/share/applications/nova-app-store.desktop
	install -Dm644 $(APPS_SRC)/data/nova-app-store.svg $(DESTDIR)$(PREFIX)/share/icons/hicolor/scalable/apps/nova-app-store.svg
