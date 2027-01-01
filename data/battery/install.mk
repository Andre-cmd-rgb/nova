# The battery's own units and root helpers: the charge limit, sleep before it
# runs out, and the power mode given back as the session ends.

INSTALL_TARGETS += install-battery
SHELL_SOURCES   += data/battery/nova-battery-limit data/battery/nova-battery-critical-apply

.PHONY: install-battery
install-battery:
	install -Dm755 data/battery/nova-battery-limit $(DESTDIR)$(NOVA_BIN)/nova-battery-limit
	install -Dm755 data/battery/nova-battery-critical-apply $(DESTDIR)$(NOVA_LIB)/nova-battery-critical-apply
	install -Dm644 data/battery/org.nova.battery.policy $(DESTDIR)$(PREFIX)/share/polkit-1/actions/org.nova.battery.policy
	install -Dm644 -t $(DESTDIR)$(SYSTEMD_SYSTEM) data/battery/nova-battery-limit.service data/battery/nova-battery-limit-sleep.service
	install -Dm644 -t $(DESTDIR)$(SYSTEMD_USER) data/battery/nova-battery.service
	install -d $(DESTDIR)$(SYSTEMD_USER)/nova-session.target.wants
	ln -sf ../nova-battery.service $(DESTDIR)$(SYSTEMD_USER)/nova-session.target.wants/nova-battery.service
