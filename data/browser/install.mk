# What theme/apps/web needs of the session: its scripts told when the session
# ends, and again when a browser or editor is opened for the first time. And
# the App Center's Chrome, held to one commit of the AUR.

INSTALL_TARGETS += install-browser

.PHONY: install-browser
install-browser:
	install -Dm644 data/browser/aur-google-chrome $(DESTDIR)$(NOVA_SHARE)/aur/google-chrome
	install -Dm644 -t $(DESTDIR)$(SYSTEMD_USER) data/browser/nova-web.service \
	  data/browser/nova-web-new.path data/browser/nova-web-new.service
	install -d $(DESTDIR)$(SYSTEMD_USER)/nova-session.target.wants
	ln -sf -t $(DESTDIR)$(SYSTEMD_USER)/nova-session.target.wants ../nova-web.service ../nova-web-new.path
