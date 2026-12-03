# Nova Ad Block: Chrome's own blocking rules, made from the filter lists in
# src/adblock/lists by nova-adblock-rules, packed as an extension and signed
# (src/adblock/build), and the managed policy that installs it in every
# Chrome and Chromium profile from the update manifest beside it. Tests:
# cargo's, and tests/unit/browser/adblock.bats.

INSTALL_TARGETS += install-adblock
SHELL_SOURCES   += src/adblock/build

.PHONY: install-adblock
install-adblock:
	@set -e; out=$$(mktemp -d); trap 'rm -rf "$$out"' EXIT; \
	src/adblock/build "$$out" $(or $(CARGO_TARGET_DIR),target)/release/nova-adblock-rules; \
	install -Dm644 -t $(DESTDIR)$(NOVA_SHARE)/browser/adblock "$$out/nova-adblock.crx" "$$out/updates.xml"; \
	install -Dm644 "$$out/policy.json" $(DESTDIR)$(SYSCONFDIR)/opt/chrome/policies/managed/nova-adblock.json; \
	install -Dm644 "$$out/policy.json" $(DESTDIR)$(SYSCONFDIR)/chromium/policies/managed/nova-adblock.json
