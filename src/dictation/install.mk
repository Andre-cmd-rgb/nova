# Dictation, a package of its own (packaging/nova-dictation): `make install`
# leaves it out, and `make install-dictation` installs it alone. Asked for
# what there is to install (CI, which tests it with the rest), it is named.

ifeq ($(filter install,$(MAKECMDGOALS)),)
INSTALL_TARGETS += install-dictation
endif

DICTATION_PLUGIN := src/shell/plugins/dictation
DICTATION_SHELL   = $(DESTDIR)$(NOVA_SHARE)/shell/plugins

.PHONY: install-dictation
install-dictation:
	install -Dm755 $(or $(CARGO_TARGET_DIR),target)/release/nova-dictate $(DESTDIR)$(NOVA_LIB)/nova-dictate
	install -Dm644 -t $(DICTATION_SHELL)/dictation $(DICTATION_PLUGIN)/manifest.json $(DICTATION_PLUGIN)/Dictation.qml
	install -Dm755 $(DICTATION_PLUGIN)/bin/dictation $(DICTATION_SHELL)/dictation/bin/dictation
	install -Dm644 -t $(DICTATION_SHELL)/settings src/shell/plugins/settings/DictationView.qml
# The running shell watches for this file, which pacman unpacks last, by its
# name, and takes away first.
	tools/plugin-index src/shell/plugins dictation | install -Dm644 /dev/stdin $(DICTATION_SHELL)/with-dictation.json
	install -Dm644 src/dictation/hypr.lua $(DESTDIR)$(NOVA_SHARE)/default/hypr/keys/dictation.lua
	install -d $(DESTDIR)$(NOVA_BIN)
	ln -sfn ../../../share/nova/shell/plugins/dictation/bin/dictation $(DESTDIR)$(NOVA_BIN)/nova-dictation
