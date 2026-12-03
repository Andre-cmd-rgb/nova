# Hardware profiles: per-model data in profiles/, a tree of folders by maker,
# series and model, chosen at run time by DMI (nova-hw-detect;
# docs/hardware/README.md). A profile folder's etc/ tree is copied into /etc by
# nova-hw-apply from a pacman hook, because modprobe, NetworkManager and
# nova-power drop-ins cannot apply to one model from /usr. Its uwsm-env goes to
# uwsm's env.d as 20-nova-<folder>, where it checks the model itself; the rest
# stays in the tree, read where it is. udev/ holds what any computer gets, by
# what it is rather than by its model.

HARDWARE_SRC := data/hardware

INSTALL_TARGETS += install-hardware
SHELL_SOURCES   += $(wildcard $(HARDWARE_SRC)/bin/*)

.PHONY: install-hardware
install-hardware:
	install -Dm755 -t $(DESTDIR)$(NOVA_BIN) $(HARDWARE_SRC)/bin/*
	install -Dm644 $(HARDWARE_SRC)/ddc-reversed $(DESTDIR)$(NOVA_SHARE)/hardware/ddc-reversed
	cd $(HARDWARE_SRC)/profiles && for f in $$(find . -type f ! -name uwsm-env); do \
	  install -Dm644 "$$f" "$(DESTDIR)$(NOVA_SHARE)/hardware/profiles/$${f#./}"; \
	done
	cd $(HARDWARE_SRC)/profiles && for f in $$(find . -type f -name uwsm-env); do \
	  d=$${f%/uwsm-env}; install -Dm644 "$$f" "$(DESTDIR)$(PREFIX)/share/uwsm/env.d/20-nova-$${d##*/}"; \
	done
	install -Dm644 -t $(DESTDIR)$(PREFIX)/share/libalpm/hooks $(HARDWARE_SRC)/hooks/*.hook
	install -Dm644 -t $(DESTDIR)$(PREFIX)/lib/udev/rules.d $(HARDWARE_SRC)/udev/*.rules
