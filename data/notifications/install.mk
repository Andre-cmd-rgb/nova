# The notifications' name on the session bus, kept for Nova's shell in Nova's
# session alone (nova-notification-name.service).

INSTALL_TARGETS += install-notifications

.PHONY: install-notifications
install-notifications:
	install -Dm644 -t $(DESTDIR)$(SYSTEMD_USER) data/notifications/nova-notification-name.service
	install -Dm644 -t $(DESTDIR)$(NOVA_SHARE)/notifications data/notifications/org.freedesktop.Notifications.service
	install -d $(DESTDIR)$(SYSTEMD_USER)/nova-session.target.wants
	ln -sf ../nova-notification-name.service $(DESTDIR)$(SYSTEMD_USER)/nova-session.target.wants/nova-notification-name.service
