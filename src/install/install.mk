# nova-home, which keeps the originals of files Nova changes in a home, and
# gnome-keyring in Nova's session alone (put-user-units: data/session/install.mk).

INSTALL_TARGETS += install-install
SHELL_SOURCES   += $(wildcard install.sh) $(wildcard src/install/bin/*)

.PHONY: install-install
install-install:
	install -Dm755 -t $(DESTDIR)$(NOVA_BIN) src/install/bin/*
	$(call put-user-units,src/install/systemd/*)
