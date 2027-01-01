# What nova-session-start puts into ~/.config/nova at an account's first Nova
# login, the account's from then on; and the settings Nova starts Hyprland's
# portal with (nova-portal-hyprland.service), which go into no home.

INSTALL_TARGETS += install-first-login

.PHONY: install-first-login
install-first-login:
	install -Dm644 -t $(DESTDIR)$(NOVA_SHARE)/first-login/hypr data/skel/.config/nova/hypr/*.lua
	install -Dm644 -t $(DESTDIR)$(NOVA_SHARE)/xdph/hypr data/skel/.config/hypr/xdph.conf
