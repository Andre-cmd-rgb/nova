# nova-home, which keeps the originals of files Nova changes in a home, and
# gnome-keyring in Nova's session alone.

INSTALL_TARGETS += install-install
SHELL_SOURCES   += $(wildcard install.sh) $(wildcard src/install/bin/*)

.PHONY: install-install
install-install:
	install -Dm755 -t $(DESTDIR)$(NOVA_BIN) src/install/bin/*
	install -Dm644 -t $(DESTDIR)$(SYSTEMD_USER) src/install/systemd/nova-keyring.service
	install -d $(DESTDIR)$(SYSTEMD_USER)/nova-session.target.wants
	ln -sf ../nova-keyring.service $(DESTDIR)$(SYSTEMD_USER)/nova-session.target.wants/nova-keyring.service
