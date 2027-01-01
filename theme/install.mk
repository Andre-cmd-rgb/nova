# Palettes, the templates every theme renders, the scripts that hand a theme to
# each app (nova-theme-apply), the wordmark, and Nova's cursor, made from
# theme/cursor's SVGs as it is installed. Nova's wallpapers, some 15 MB that
# change far less often, are a package of their own (packaging/nova-wallpapers):
# `make install-wallpapers` draws them with the theme engine.

INSTALL_TARGETS += install-theme-data install-cursor
# Without its programs the cursor would fail only after the rest was in place.
INSTALL_TARGETS := install-cursor-tools $(INSTALL_TARGETS)
# An app's script has its app's name; a file beside it has an ending.
THEME_APPS := $(foreach file,$(wildcard theme/apps/*/*),$(if $(suffix $(file)),,$(file)))
SHELL_SOURCES += theme/cursor/build theme/wallpapers/render theme/wallpapers/version $(THEME_APPS)

.PHONY: install-theme-data install-wallpapers install-cursor install-cursor-tools
install-cursor-tools:
	theme/cursor/build --tools

install-theme-data:
	install -d $(DESTDIR)$(NOVA_SHARE)/themes
	cp -r --no-preserve=mode,ownership theme/palettes/. $(DESTDIR)$(NOVA_SHARE)/themes/
	install -Dm644 -t $(DESTDIR)$(NOVA_SHARE)/templates theme/templates/*.tpl
	install -Dm755 -t $(DESTDIR)$(NOVA_LIB)/theme.d $(THEME_APPS)
	install -Dm644 -t $(DESTDIR)$(NOVA_SHARE)/wordmark theme/wordmark/nova.svg.tpl theme/wordmark/nova.txt
	install -Dm644 theme/wordmark/icon.svg $(DESTDIR)$(PREFIX)/share/icons/hicolor/scalable/apps/nova.svg
	install -Dm644 theme/wordmark/icon-symbolic.svg $(DESTDIR)$(PREFIX)/share/icons/hicolor/symbolic/apps/nova-symbolic.svg

install-wallpapers:
	theme/wallpapers/render $(or $(CARGO_TARGET_DIR),target)/release/nova-theme $(DESTDIR)$(NOVA_SHARE)/wallpapers

install-cursor:
	theme/cursor/build $(DESTDIR)$(PREFIX)/share/icons/Nova
