# The battery charge limit: `nova battery limit` asks nova-battery-limit-apply,
# through pkexec, to write it; a udev rule and a oneshot unit put it back when a
# battery appears. Tests live in tests/unit/battery. And what UPower does when
# the battery is nearly empty, in /etc since UPower reads nowhere else; and the
# root half of Nova's own hibernate before a battery that runs out early
# (nova-battery-critical-apply, its unit, and the polkit rule that lets the
# person at the computer start that unit).

INSTALL_TARGETS += install-battery
SHELL_SOURCES   += data/battery/nova-battery-limit data/battery/nova-battery-limit-apply data/battery/nova-battery-critical-apply

.PHONY: install-battery
install-battery:
	install -Dm755 data/battery/nova-battery-limit $(DESTDIR)$(NOVA_BIN)/nova-battery-limit
	install -Dm755 data/battery/nova-battery-limit-apply $(DESTDIR)$(NOVA_LIB)/nova-battery-limit-apply
	install -Dm644 data/battery/org.nova.battery-limit.policy $(DESTDIR)$(PREFIX)/share/polkit-1/actions/org.nova.battery-limit.policy
	install -Dm644 data/battery/nova-battery-limit.service $(DESTDIR)$(SYSTEMD_SYSTEM)/nova-battery-limit.service
	install -Dm644 data/battery/90-nova-battery-limit.rules $(DESTDIR)$(PREFIX)/lib/udev/rules.d/90-nova-battery-limit.rules
	install -Dm644 data/battery/upower.conf $(DESTDIR)$(SYSCONFDIR)/UPower/UPower.conf.d/10-nova.conf
	install -Dm755 data/battery/nova-battery-critical-apply $(DESTDIR)$(NOVA_LIB)/nova-battery-critical-apply
	install -Dm644 data/battery/nova-battery-critical.service $(DESTDIR)$(SYSTEMD_SYSTEM)/nova-battery-critical.service
	install -Dm644 data/battery/50-nova-battery-critical.rules $(DESTDIR)$(PREFIX)/share/polkit-1/rules.d/50-nova-battery-critical.rules
