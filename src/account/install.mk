# The account's password and its secrets (README.md): Settings' Change
# Password (Rust, built by the root cargo workspace), and the store apps keep
# their passwords in, opened as the session starts. And the target that keeps
# another polkit agent out of it (src/shell/plugins/polkit). Tests live in
# tests/unit/session (password-change.bats, keyring-start.bats) and
# tests/unit/shell/prompts-wiring.bats.

INSTALL_TARGETS += install-account
SHELL_SOURCES   += src/account/nova-keyring-start

.PHONY: install-account
install-account:
	install -Dm755 $(or $(CARGO_TARGET_DIR),target)/release/nova-password-change $(DESTDIR)$(NOVA_BIN)/nova-password-change
	install -Dm755 src/account/nova-keyring-start $(DESTDIR)$(NOVA_LIB)/nova-keyring-start
	install -Dm644 -t $(DESTDIR)$(SYSTEMD_USER) src/account/nova-keyring.service src/account/nova-polkit.target
	install -d $(DESTDIR)$(SYSTEMD_USER)/nova-session.target.wants
	ln -sf -t $(DESTDIR)$(SYSTEMD_USER)/nova-session.target.wants ../nova-keyring.service ../nova-polkit.target
