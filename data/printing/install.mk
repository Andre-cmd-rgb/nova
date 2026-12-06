# Printing: CUPS's web pages off, so that cupsd ends when idle, and its socket
# also on localhost:631. Tests live in
# tests/unit/printing.

PRINTING_SRC := data/printing

INSTALL_TARGETS += install-printing
SHELL_SOURCES   += $(PRINTING_SRC)/bin/nova-cups-web

.PHONY: install-printing
install-printing:
	install -Dm755 -t $(DESTDIR)$(NOVA_BIN) $(PRINTING_SRC)/bin/*
	install -Dm644 -t $(DESTDIR)$(PREFIX)/share/libalpm/hooks $(PRINTING_SRC)/hooks/*.hook
	install -Dm644 $(PRINTING_SRC)/systemd/cups-socket.conf $(DESTDIR)$(SYSTEMD_SYSTEM)/cups.socket.d/10-nova.conf
