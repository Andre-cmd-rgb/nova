# nova-shell: the Quickshell desktop and the greeter entry point, run from
# $NOVA_PATH/shell. Plugin helper scripts keep their executable bit, and the
# ones people run are linked into the nova CLI: nova screentime, nova
# mobile-data, nova dictation. Battery Life's helper is nova-battery, a
# program of its own (src/battery), and its bin/batterylife a link to that
# install-battery-life makes. The plugins' manifests are also collected into
# plugins/index.json, the one file the shell reads to find its plugins. The
# Calculator's desktop entry and icon put it among the apps. The allocator's,
# Qt's buffer and the caches' settings (alloc/, Rust, built by the root cargo
# workspace) are a library nova-launch-shell preloads into Quickshell.
# nova-shell, which calls a function of the running shell for scripts, keys
# and the shell itself, is a program of its own (ipc/, Rust too): it speaks
# Quickshell's IPC itself rather than start a Quickshell for each call.
# The clipboard history's text watcher runs nova-clipboard-capture
# (clipboard/, Rust, the same workspace) at every text copied, by name from
# Nova's bin. The menu's apps are read by nova-app-library (app-library/,
# Rust too), which services/AppLibrary.qml runs as services/app-library, a
# link to it.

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
