# The `nova` command and the helpers it runs.

INSTALL_TARGETS += install-cli
SHELL_SOURCES   += src/cli/nova $(wildcard src/cli/bin/*) src/cli/completions/nova.bash

.PHONY: install-cli
install-cli:
	install -Dm755 src/cli/nova $(DESTDIR)$(PREFIX)/bin/nova
	install -Dm755 -t $(DESTDIR)$(NOVA_BIN) src/cli/bin/*
	install -Dm644 src/cli/completions/nova.fish $(DESTDIR)$(PREFIX)/share/fish/vendor_completions.d/nova.fish
	install -Dm644 src/cli/completions/nova.bash $(DESTDIR)$(PREFIX)/share/bash-completion/completions/nova
	install -Dm644 src/cli/completions/_nova $(DESTDIR)$(PREFIX)/share/zsh/site-functions/_nova
	install -Dm644 src/cli/shortcuts.lua $(DESTDIR)$(NOVA_SHARE)/shortcuts.lua
	install -Dm644 data/hardware/ddc-reversed $(DESTDIR)$(NOVA_SHARE)/hardware/ddc-reversed
