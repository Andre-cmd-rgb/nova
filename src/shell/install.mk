# The shell: its files under $NOVA_PATH/shell, its plugins' manifests collected
# into plugins/index.json, and its own programs: the library nova-launch-shell
# preloads (alloc/), nova-shell (ipc/), the clipboard's watcher (clipboard/) and
# the menu's reader of the apps (app-library/).

INSTALL_TARGETS += install-shell
QML_DIRS        += src/shell
SHELL_SOURCES   += $(shell find src/shell -name '*.sh' -o -path '*/plugins/*/bin/*' -type f)

# CLI name, then the plugin directory and script it runs
SHELL_CLI :=

# Dictation is a package of its own (src/dictation/install.mk).
NOT_DICTATION := ! -path './plugins/dictation/*' ! -name DictationView.qml

SHELL_DATA := $(shell cd src/shell && find . -type f $(NOT_DICTATION) \( -name '*.qml' -o -name '*.js' -o -name qmldir -o -name '*.json' \))
SHELL_EXEC := $(shell cd src/shell && find . -type f $(NOT_DICTATION) \( -name '*.sh' -o -path './plugins/*/bin/*' \) ! -path '*/test/*')

.PHONY: install-shell
install-shell:
	cd src/shell && for f in $(SHELL_DATA); do install -Dm644 "$$f" "$(DESTDIR)$(NOVA_SHARE)/shell/$$f"; done
	cd src/shell && for f in $(SHELL_EXEC); do install -Dm755 "$$f" "$(DESTDIR)$(NOVA_SHARE)/shell/$$f"; done
	tools/plugin-index src/shell/plugins >"$(DESTDIR)$(NOVA_SHARE)/shell/plugins/index.json.new"
	chmod 644 "$(DESTDIR)$(NOVA_SHARE)/shell/plugins/index.json.new"
	mv "$(DESTDIR)$(NOVA_SHARE)/shell/plugins/index.json.new" "$(DESTDIR)$(NOVA_SHARE)/shell/plugins/index.json"
	install -d $(DESTDIR)$(NOVA_BIN)
	for link in $(SHELL_CLI); do \
	  ln -sfn "../../../share/nova/shell/plugins/$${link#*:}" "$(DESTDIR)$(NOVA_BIN)/nova-$${link%%:*}"; \
	done
	install -Dm644 src/shell/plugins/calculator/nova-calculator.desktop $(DESTDIR)$(PREFIX)/share/applications/nova-calculator.desktop
	install -Dm644 src/shell/plugins/calculator/nova-calculator.svg $(DESTDIR)$(PREFIX)/share/icons/hicolor/scalable/apps/nova-calculator.svg
	install -Dm755 $(or $(CARGO_TARGET_DIR),target)/release/libnova_shell_alloc.so $(DESTDIR)$(NOVA_LIB)/libnova_shell_alloc.so
	install -Dm755 $(or $(CARGO_TARGET_DIR),target)/release/nova-shell $(DESTDIR)$(NOVA_BIN)/nova-shell
	install -Dm755 $(or $(CARGO_TARGET_DIR),target)/release/nova-clipboard-capture $(DESTDIR)$(NOVA_BIN)/nova-clipboard-capture
	install -Dm755 $(or $(CARGO_TARGET_DIR),target)/release/nova-app-library $(DESTDIR)$(NOVA_LIB)/nova-app-library
	ln -sfn ../../../../lib/nova/nova-app-library $(DESTDIR)$(NOVA_SHARE)/shell/services/app-library
