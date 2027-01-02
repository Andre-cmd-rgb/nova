# The login screen: greetd with Nova's settings, in a unit of Nova's own that
# nothing starts until `nova login on`. Its two PAM files and
# nova-greeter-session are in data/session, and the greeter itself in src/shell.
# The backdrop is the lock's of the first theme's wallpaper, for who has never
# used Nova.
#
# With it goes what the computer shows before it: a theme for plymouth, and
# nova-boot-screen, which sets that and Limine's menu.

LOGIN_SRC := src/login
LOGIN_THEME = $(or $(CARGO_TARGET_DIR),target)/release/nova-theme

LOGIN_PLYMOUTH = $(DESTDIR)$(PREFIX)/share/plymouth/themes/nova

INSTALL_TARGETS += install-login
SHELL_SOURCES   += $(LOGIN_SRC)/nova-boot-screen $(LOGIN_SRC)/pictures $(LOGIN_SRC)/nova-greeter-list $(LOGIN_SRC)/nova-greeter-run $(LOGIN_SRC)/theme.d/greeter

.PHONY: install-login
install-login:
	install -Dm644 -t $(DESTDIR)$(SYSTEMD_SYSTEM) $(LOGIN_SRC)/nova-login.service
	install -Dm755 -t $(DESTDIR)$(NOVA_LIB) $(LOGIN_SRC)/nova-greeter-list $(LOGIN_SRC)/nova-greeter-run $(LOGIN_SRC)/nova-boot-screen
	install -Dm755 -t $(DESTDIR)$(NOVA_LIB)/theme.d $(LOGIN_SRC)/theme.d/greeter
	install -Dm644 data/session/greetd/config.toml $(DESTDIR)$(NOVA_SHARE)/session/greetd.toml
	install -Dm644 data/session/greeter/greeter-hyprland.lua $(DESTDIR)$(NOVA_SHARE)/greeter/hyprland.lua
	$(LOGIN_THEME) backdrop theme/palettes/catppuccin/colors.toml $(DESTDIR)$(NOVA_SHARE)/greeter/backdrop.ppm
	install -Dm644 -t $(LOGIN_PLYMOUTH) $(LOGIN_SRC)/plymouth/nova.plymouth $(LOGIN_SRC)/plymouth/nova.script
	$(LOGIN_SRC)/pictures $(LOGIN_PLYMOUTH)
