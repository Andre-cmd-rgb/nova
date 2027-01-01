# The account's password and its secrets (README.md): Settings' Change
# Password (Rust, built by the root cargo workspace), and the store apps keep
# their passwords in, opened as the session starts. Tests live in
# tests/unit/session (password-change.bats, keyring-start.bats).

INSTALL_TARGETS += install-account
SHELL_SOURCES   += src/account/nova-keyring-start

.PHONY: install-account
install-account:
	install -Dm755 $(or $(CARGO_TARGET_DIR),target)/release/nova-password-change $(DESTDIR)$(NOVA_BIN)/nova-password-change
	install -Dm755 src/account/nova-keyring-start $(DESTDIR)$(NOVA_LIB)/nova-keyring-start
	install -Dm644 src/account/nova-keyring.service $(DESTDIR)$(SYSTEMD_USER)/nova-keyring.service
	install -d $(DESTDIR)$(SYSTEMD_USER)/nova-session.target.wants
	ln -sf ../nova-keyring.service $(DESTDIR)$(SYSTEMD_USER)/nova-session.target.wants/nova-keyring.service
