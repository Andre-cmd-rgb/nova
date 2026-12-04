# The `nova` dispatcher and the helpers it runs, and the pacman hooks that
# write Nova's name and version into /etc/os-release (nova-os-release);
# nova-pacman-local, sourced by nova update and the shell's
# hidden-entries.sh, reads pacman's database where they would ask pacman.

INSTALL_TARGETS += install-cli
SHELL_SOURCES   += src/cli/nova $(wildcard src/cli/bin/*) src/cli/nova-pacman-local

.PHONY: install-cli
install-cli:
	install -Dm755 src/cli/nova $(DESTDIR)$(PREFIX)/bin/nova
	install -Dm755 -t $(DESTDIR)$(NOVA_BIN) src/cli/bin/*
	install -Dm644 src/cli/nova-pacman-local $(DESTDIR)$(NOVA_LIB)/nova-pacman-local
	install -Dm644 -t $(DESTDIR)$(PREFIX)/share/libalpm/hooks src/cli/hooks/*.hook
	install -Dm644 src/cli/org.nova.update.policy $(DESTDIR)$(PREFIX)/share/polkit-1/actions/org.nova.update.policy
	install -Dm644 src/cli/retired $(DESTDIR)$(NOVA_SHARE)/retired
	install -Dm644 src/cli/shortcuts.lua $(DESTDIR)$(NOVA_SHARE)/shortcuts.lua
