# The session's user units. Each is wanted by nova-session.target alone: no
# other desktop on the computer starts any of them.

INSTALL_TARGETS += install-systemd

SESSION_WANTS := nova-speaker-tuning-auto.service nova-flatpak-gl.service \
	nova-apps-autoupdate.timer nova-recover-internal-monitor.service

.PHONY: install-systemd
install-systemd:
	install -Dm644 -t $(DESTDIR)$(SYSTEMD_USER) data/systemd/user/*.service data/systemd/user/*.timer
	install -d $(DESTDIR)$(SYSTEMD_USER)/nova-session.target.wants
	for unit in $(SESSION_WANTS); do \
	  ln -sf "../$$unit" "$(DESTDIR)$(SYSTEMD_USER)/nova-session.target.wants/$$unit"; \
	done
