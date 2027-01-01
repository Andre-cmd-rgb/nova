# nova doctor and nova report.

INSTALL_TARGETS += install-doctor
SHELL_SOURCES   += $(wildcard src/doctor/nova-*)

.PHONY: install-doctor
install-doctor:
	install -Dm755 -t $(DESTDIR)$(NOVA_BIN) src/doctor/nova-doctor src/doctor/nova-report
