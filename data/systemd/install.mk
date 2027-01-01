# The session's user units (put-user-units: data/session/install.mk).

INSTALL_TARGETS += install-systemd

.PHONY: install-systemd
install-systemd:
	$(call put-user-units,$(wildcard data/systemd/user/*))
