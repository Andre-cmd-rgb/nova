# Battery Life (nova battery) and the battery panel's line (nova-battery-info):
# one Rust crate, two programs, built by the root cargo workspace. They run
# all session on a laptop, a sample a minute on battery and a look each time
# the power panel or Battery Life's page is open, so they read the kernel's
# files themselves and start no interpreter. The shell's plugin runs its
# helper beside its own files, bin/batterylife, which leads to nova-battery.
# Tests live in the crate (cargo test), src/battery/tests/roundtrip.sh and
# tests/unit/battery.

INSTALL_TARGETS += install-battery-life
SHELL_SOURCES   += src/battery/tests/roundtrip.sh
TEST_SCRIPTS    += src/battery/tests/roundtrip.sh

.PHONY: install-battery-life
install-battery-life:
	install -Dm755 $(or $(CARGO_TARGET_DIR),target)/release/nova-battery $(DESTDIR)$(NOVA_BIN)/nova-battery
	install -Dm755 $(or $(CARGO_TARGET_DIR),target)/release/nova-battery-info $(DESTDIR)$(NOVA_BIN)/nova-battery-info
	install -d $(DESTDIR)$(NOVA_SHARE)/shell/plugins/batterylife/bin
	ln -sfn ../../../../../../lib/nova/bin/nova-battery $(DESTDIR)$(NOVA_SHARE)/shell/plugins/batterylife/bin/batterylife
