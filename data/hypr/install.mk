# Hyprland defaults. Lua requires them as default.hypr.*, so they live under
# $NOVA_PATH/default/hypr.

INSTALL_TARGETS += install-hypr

HYPR_FILES := $(shell cd data/hypr && find . -name '*.lua')
HYPR_UNITS := nova-hyprland-config.path nova-hyprland-config.service

.PHONY: install-hypr
install-hypr:
	cd data/hypr && for f in $(HYPR_FILES); do install -Dm644 "$$f" "$(DESTDIR)$(NOVA_SHARE)/default/hypr/$$f"; done
	install -d $(DESTDIR)$(SYSTEMD_USER)/nova-session.target.wants
	for unit in $(HYPR_UNITS); do \
	  install -Dm644 -t "$(DESTDIR)$(SYSTEMD_USER)" "data/hypr/systemd/$$unit"; \
	  ln -sf "../$$unit" "$(DESTDIR)$(SYSTEMD_USER)/nova-session.target.wants/$$unit"; \
	done
