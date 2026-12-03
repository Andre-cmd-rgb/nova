# The clock and the time zone: what lets Settings → Date & Time, the menu's
# Update → Timezone and the weather's automatic time zone (nova time, in
# src/cli) set the zone and network time without asking for a password.

INSTALL_TARGETS += install-time

.PHONY: install-time
install-time:
	install -Dm644 data/time/50-nova-time.rules $(DESTDIR)$(PREFIX)/share/polkit-1/rules.d/50-nova-time.rules
