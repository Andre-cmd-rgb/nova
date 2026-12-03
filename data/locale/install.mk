# The locales there are: `nova locale` (src/cli) asks nova-locale-apply,
# through pkexec, to make one glibc supports and this computer has not made
# yet. Tests live in tests/unit/locale.

INSTALL_TARGETS += install-locale
SHELL_SOURCES   += data/locale/nova-locale-apply

.PHONY: install-locale
install-locale:
	install -Dm755 data/locale/nova-locale-apply $(DESTDIR)$(NOVA_LIB)/nova-locale-apply
	install -Dm644 data/locale/org.nova.locale.policy $(DESTDIR)$(PREFIX)/share/polkit-1/actions/org.nova.locale.policy
