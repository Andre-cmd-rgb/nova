# nova-battery: what the battery is doing and its record, for the shell's
# battery service, Settings, the bar's battery menu and the terminal.

INSTALL_TARGETS += install-battery-program

.PHONY: install-battery-program
install-battery-program:
	install -Dm755 $(or $(CARGO_TARGET_DIR),target)/release/nova-battery $(DESTDIR)$(NOVA_BIN)/nova-battery
	ln -sf nova-battery $(DESTDIR)$(NOVA_BIN)/nova-battery-info
