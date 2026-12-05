# Boot chain: initramfs, Limine, snapper and the fallback guard. snapper owns
# /etc/conf.d/snapper, so its config ships as a template: nova-install runs
# `snapper -c root create-config --template nova /`. Its plugin,
# 90-nova-doctor, has the session read limine-snapper-sync's errors after
# each snapshot (data/systemd/install.mk).
#
# An update that replaces the running kernel takes its modules with it, and
# until the restart a device plugged in found no driver. kernel-modules-hook
# keeps them there until then; its linux-modules-cleanup.service, on for
# everyone like a package's own .wants link, clears them at the next boot.
# Tests live in tests/unit/installer.

BOOT_SRC     := data/boot
BOOT_HOOKS   := $(PREFIX)/share/libalpm/hooks

INSTALL_TARGETS += install-boot
SHELL_SOURCES   += $(wildcard $(BOOT_SRC)/bin/*) $(BOOT_SRC)/mkinitcpio/install/nova-blacklist \
                   $(BOOT_SRC)/snapper/plugins/90-nova-doctor

.PHONY: install-boot
install-boot:
	install -Dm644 $(BOOT_SRC)/mkinitcpio/10-nova.conf $(DESTDIR)$(SYSCONFDIR)/mkinitcpio.conf.d/10-nova.conf
	install -Dm644 $(BOOT_SRC)/mkinitcpio/install/nova-blacklist $(DESTDIR)$(PREFIX)/lib/initcpio/install/nova-blacklist
	install -Dm644 $(BOOT_SRC)/limine/10-nova.conf $(DESTDIR)$(SYSCONFDIR)/limine-entry-tool.d/10-nova.conf
	install -Dm644 $(BOOT_SRC)/limine/limine.conf $(DESTDIR)$(NOVA_SHARE)/boot/limine.conf
	install -Dm644 $(BOOT_SRC)/snapper/root $(DESTDIR)$(PREFIX)/share/snapper/config-templates/nova
	install -Dm755 $(BOOT_SRC)/snapper/plugins/90-nova-doctor $(DESTDIR)$(PREFIX)/lib/snapper/plugins/90-nova-doctor
	install -Dm644 -t $(DESTDIR)$(BOOT_HOOKS) $(BOOT_SRC)/hooks/*.hook
	install -Dm755 -t $(DESTDIR)$(NOVA_BIN) $(BOOT_SRC)/bin/*
	install -d $(DESTDIR)$(SYSTEMD_SYSTEM)/basic.target.wants
	ln -sf ../linux-modules-cleanup.service $(DESTDIR)$(SYSTEMD_SYSTEM)/basic.target.wants/linux-modules-cleanup.service
