# The `nova` command and the helpers it runs.

INSTALL_TARGETS += install-cli
SHELL_SOURCES   += src/cli/nova $(wildcard src/cli/bin/*)

.PHONY: install-cli
install-cli:
	install -Dm755 src/cli/nova $(DESTDIR)$(PREFIX)/bin/nova
	install -Dm755 -t $(DESTDIR)$(NOVA_BIN) src/cli/bin/*
	install -Dm644 src/cli/shortcuts.lua $(DESTDIR)$(NOVA_SHARE)/shortcuts.lua
	install -Dm644 data/hardware/ddc-reversed $(DESTDIR)$(NOVA_SHARE)/hardware/ddc-reversed
