# Sleep: nova-sleep, the system-sleep hook every Nova computer runs around
# each sleep (src/sleep/system-sleep), and `nova sleep report`, which reads
# what it wrote (nova-sleep-report, Rust, built by the root cargo
# workspace). docs/power.md says what it shows, docs/ARCHITECTURE.md how.

SLEEP_SRC := src/sleep

INSTALL_TARGETS += install-sleep
SHELL_SOURCES   += $(SLEEP_SRC)/system-sleep/nova-sleep

.PHONY: install-sleep
install-sleep:
	install -Dm755 $(or $(CARGO_TARGET_DIR),target)/release/nova-sleep-report $(DESTDIR)$(NOVA_BIN)/nova-sleep-report
	install -Dm755 $(SLEEP_SRC)/system-sleep/nova-sleep $(DESTDIR)$(PREFIX)/lib/systemd/system-sleep/nova-sleep
