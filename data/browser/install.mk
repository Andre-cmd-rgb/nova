# Chrome in the theme's colours, and without its first-run questions, by the
# policies Chrome and Chromium read for every profile.

INSTALL_TARGETS += install-browser
SHELL_SOURCES   += data/browser/nova-browser-theme

.PHONY: install-browser
install-browser:
	install -Dm755 data/browser/nova-browser-theme $(DESTDIR)$(NOVA_LIB)/nova-browser-theme
	install -Dm644 data/browser/aur-google-chrome $(DESTDIR)$(NOVA_SHARE)/aur/google-chrome
	install -Dm644 -t $(DESTDIR)$(SYSTEMD_SYSTEM) data/browser/nova-browser-theme.path data/browser/nova-browser-theme.service
	install -d -m755 $(DESTDIR)$(SYSCONFDIR)/opt/chrome/policies/managed $(DESTDIR)$(SYSCONFDIR)/chromium/policies/managed
	install -m644 data/browser/nova-first-run.json $(DESTDIR)$(SYSCONFDIR)/opt/chrome/policies/managed/nova-first-run.json
	install -m644 data/browser/nova-first-run.json $(DESTDIR)$(SYSCONFDIR)/chromium/policies/managed/nova-first-run.json
	install -d $(DESTDIR)$(SYSTEMD_SYSTEM)/paths.target.wants $(DESTDIR)$(SYSTEMD_SYSTEM)/multi-user.target.wants
	ln -sf ../nova-browser-theme.path $(DESTDIR)$(SYSTEMD_SYSTEM)/paths.target.wants/nova-browser-theme.path
	ln -sf ../nova-browser-theme.service $(DESTDIR)$(SYSTEMD_SYSTEM)/multi-user.target.wants/nova-browser-theme.service
