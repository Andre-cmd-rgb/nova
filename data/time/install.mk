# The time zone: the root half of `nova time` (src/cli), and who may run it.

INSTALL_TARGETS += install-time
SHELL_SOURCES   += data/time/nova-time-zone-apply

.PHONY: install-time
install-time:
	install -Dm755 data/time/nova-time-zone-apply $(DESTDIR)$(NOVA_LIB)/nova-time-zone-apply
	install -Dm644 data/time/org.nova.time-zone.policy $(DESTDIR)$(PREFIX)/share/polkit-1/actions/org.nova.time-zone.policy
