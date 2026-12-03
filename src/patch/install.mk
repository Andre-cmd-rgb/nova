# Nova patches: fixes for one computer's faults, kept across reinstalls by
# export and add (docs/patches.md). nova patch is the command, and
# nova-patch-apply its root half, through pkexec; nova-patch-ram, sourced by
# it and by nova doctor, the list of bad memory. nova-patch-ram.service
# finishes a memory test at the start that runs it, and does nothing at any
# other; nova-patch-ram-offline.service, early in every start with a list,
# sets aside what of it the boot entry did not.

PATCH_SRC := src/patch

INSTALL_TARGETS += install-patch
SHELL_SOURCES   += $(PATCH_SRC)/bin/nova-patch $(PATCH_SRC)/bin/nova-patch-apply $(PATCH_SRC)/bin/nova-patch-ram

.PHONY: install-patch
install-patch:
	install -Dm755 $(PATCH_SRC)/bin/nova-patch $(DESTDIR)$(NOVA_BIN)/nova-patch
	install -Dm755 $(PATCH_SRC)/bin/nova-patch-apply $(DESTDIR)$(NOVA_LIB)/nova-patch-apply
	install -Dm644 $(PATCH_SRC)/bin/nova-patch-ram $(DESTDIR)$(NOVA_LIB)/nova-patch-ram
	install -Dm644 $(PATCH_SRC)/polkit/org.nova.patch.policy $(DESTDIR)$(PREFIX)/share/polkit-1/actions/org.nova.patch.policy
	install -Dm644 $(PATCH_SRC)/systemd/nova-patch-ram.service $(DESTDIR)$(SYSTEMD_SYSTEM)/nova-patch-ram.service
	install -d $(DESTDIR)$(SYSTEMD_SYSTEM)/multi-user.target.wants
	ln -sf ../nova-patch-ram.service $(DESTDIR)$(SYSTEMD_SYSTEM)/multi-user.target.wants/nova-patch-ram.service
	install -Dm644 $(PATCH_SRC)/systemd/nova-patch-ram-offline.service $(DESTDIR)$(SYSTEMD_SYSTEM)/nova-patch-ram-offline.service
	install -d $(DESTDIR)$(SYSTEMD_SYSTEM)/sysinit.target.wants
	ln -sf ../nova-patch-ram-offline.service $(DESTDIR)$(SYSTEMD_SYSTEM)/sysinit.target.wants/nova-patch-ram-offline.service
