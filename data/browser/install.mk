# Chrome's toolbar follows the theme: a root path unit turns the color the
# theme engine mirrors (as the user) into Chrome's managed policy. And Chrome's
# first-run questions are answered by policy (nova-first-run.json): no usage
# statistics or crash reports sent to Google, which also skips the dialog that
# asks; no check or prompt to be the default browser, which Settings → Default
# Apps sets; no promotional pages. And Chrome itself, after an install that
# could not build it: a root timer, inert unless the installer left
# /var/lib/nova/browser-pending, builds and installs it once the computer is
# online (nova-browser-install). The commit of Chrome's AUR recipe this release
# was read against (aur-google-chrome), which nova apps install compares a
# first build's recipe with. Tests live in tests/unit/browser.

INSTALL_TARGETS += install-browser
SHELL_SOURCES   += data/browser/nova-browser-theme data/browser/nova-browser-install

.PHONY: install-browser
install-browser:
	install -Dm755 data/browser/nova-browser-theme $(DESTDIR)$(NOVA_LIB)/nova-browser-theme
	install -Dm755 data/browser/nova-browser-install $(DESTDIR)$(NOVA_LIB)/nova-browser-install
	install -Dm644 data/browser/aur-google-chrome $(DESTDIR)$(NOVA_SHARE)/aur/google-chrome
	install -Dm644 -t $(DESTDIR)$(SYSTEMD_SYSTEM) data/browser/nova-browser-theme.path data/browser/nova-browser-theme.service \
	  data/browser/nova-browser-install.service data/browser/nova-browser-install.timer
	install -d -m755 $(DESTDIR)$(SYSCONFDIR)/opt/chrome/policies/managed $(DESTDIR)$(SYSCONFDIR)/chromium/policies/managed
	install -m644 data/browser/nova-first-run.json $(DESTDIR)$(SYSCONFDIR)/opt/chrome/policies/managed/nova-first-run.json
	install -m644 data/browser/nova-first-run.json $(DESTDIR)$(SYSCONFDIR)/chromium/policies/managed/nova-first-run.json
	install -d $(DESTDIR)$(SYSTEMD_SYSTEM)/paths.target.wants $(DESTDIR)$(SYSTEMD_SYSTEM)/multi-user.target.wants \
	  $(DESTDIR)$(SYSTEMD_SYSTEM)/timers.target.wants
	ln -sf ../nova-browser-theme.path $(DESTDIR)$(SYSTEMD_SYSTEM)/paths.target.wants/nova-browser-theme.path
	ln -sf ../nova-browser-theme.service $(DESTDIR)$(SYSTEMD_SYSTEM)/multi-user.target.wants/nova-browser-theme.service
	ln -sf ../nova-browser-install.timer $(DESTDIR)$(SYSTEMD_SYSTEM)/timers.target.wants/nova-browser-install.timer
