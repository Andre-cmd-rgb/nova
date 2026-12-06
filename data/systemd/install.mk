# systemd: the session's user units (with the graphics cards Hyprland alone
# starts with, nova-hw-desktop-gpus, in a drop-in for uwsm's unit, and the
# notice for a display it could not take, nova-desktop-gpus.path), Nova's
# logind and sleep policy, PID 1's restart without a hardware watchdog
# (system.conf.d), the
# memory setup (zram, the reclaim sysctls and the reserve nova-memory-reserve
# sizes at boot, systemd-oomd), the desktop's larger share of the CPU
# (session.slice.d, docs/performance.md), BBR for what the computer sends
# (with its module), and the ntsync module Wine and Proton use, loaded at boot. The monitor
# recovery, the speaker tuning's login check, the look for failed services,
# the check of Flatpak's NVIDIA runtime (nova-flatpak-gl) and the daily
# update of Flathub's apps (nova-apps-autoupdate, which the App Center's
# setting turns off) are on for everyone (the lock before sleep and Bluetooth pairing's questions are
# nova-sessiond's, src/session); the tuning itself is enabled per machine by
# nova-audio-tuning, which that check runs. Vendor config goes in /usr/lib
# so /etc stays the administrator's.
#
# What starts at login is Nova's choice, not each package's: uwsm starts every
# entry in /etc/xdg/autostart (systemd-xdg-autostart-generator makes each an
# app-<name>@autostart.service), so the ones Nova does not want are masked here,
# over the generator's units, which rank below /usr/lib. The printer applet
# (system-config-printer) held 40 MB all day to wait for printing: Nova has
# Settings' Printers page and nova-sessiond's printing duty instead, and no
# longer installs it, but a computer that had it keeps it until nova update
# takes it out (src/cli/retired), or for good when pacman updates it alone.
# limine-snapper-notify follows every error in the system log, all day,
# to tell of its own few; nova-doctor-services says the errors snapper's
# plugin writes to the journal when a snapshot cannot reach the boot menu,
# and a failed limine-snapper-sync. The install test fails when a package
# autostart Nova has not chosen runs (tests/install/probe).
#
# nova-doctor-services looks at login, and when it is told to: by the
# OnFailure= each of Nova's units has, the user's and the system's, of every
# kind that can fail (doctor/on-failure.conf, a prefix drop-in in
# nova-.service.d, nova-.socket.d, nova-.timer.d and nova-.path.d; a target
# never fails), and at the end of each of limine-snapper-sync's runs
# (limine-snapper-.service.d). Its own units have doctor/own.conf, of the
# same name, in place of it. A system unit's has the system's
# nova-doctor-services.service touch /run/nova-doctor-services.look, which
# the user's .path watches, as does snapper's plugin (data/boot,
# /usr/lib/snapper/plugins). It looked every ten minutes, on a timer, until
# 2026-12-04: bash, two systemctl calls and the journal each time.
AUTOSTART_OFF := print-applet limine-snapper-notify

# systemd's units that measure into the TPM's PCRs (every one with
# ConditionSecurity=measured-os but the key setup's and the TPM's clear),
# which run only with nova.tpm2 (system/tpm2-measure.conf).
TPM2_MEASURE_UNITS := systemd-pcrphase-initrd.service systemd-pcrphase-sysinit.service \
  systemd-pcrphase.service systemd-pcrphase-factory-reset.service \
  systemd-pcrphase-storage-target-mode.service systemd-pcrosseparator.service \
  systemd-pcrnvdone.service systemd-pcrmachine.service systemd-pcrproduct.service \
  systemd-pcrfs-root.service systemd-pcrfs@.service systemd-pcrlogin@.service

INSTALL_TARGETS += install-systemd
SHELL_SOURCES   += data/systemd/nova-memory-reserve

.PHONY: install-systemd
install-systemd:
	install -Dm644 -t $(DESTDIR)$(SYSTEMD_USER) data/systemd/user/*.service data/systemd/user/*.timer data/systemd/user/*.path
	install -Dm644 -t $(DESTDIR)$(SYSTEMD_USER)/app.slice.d data/systemd/user/app.slice.d/*.conf
	install -Dm644 -t $(DESTDIR)$(SYSTEMD_USER)/session.slice.d data/systemd/user/session.slice.d/*.conf
	install -Dm644 -t $(DESTDIR)$(SYSTEMD_USER)/app-.service.d data/systemd/user/app-.service.d/*.conf
	install -Dm644 -t '$(DESTDIR)$(SYSTEMD_USER)/wayland-wm@hyprland.desktop.service.d' 'data/systemd/user/wayland-wm@hyprland.desktop.service.d/10-nova-desktop-gpus.conf'
	install -Dm644 -t $(DESTDIR)$(SYSTEMD_SYSTEM) data/systemd/system/nova-doctor-services.service
	for dir in $(DESTDIR)$(SYSTEMD_SYSTEM) $(DESTDIR)$(SYSTEMD_USER); do \
	  for kind in service socket timer path; do \
	    install -Dm644 data/systemd/doctor/on-failure.conf "$$dir/nova-.$$kind.d/10-nova-doctor.conf" || exit; \
	  done; \
	done
	install -Dm644 data/systemd/doctor/own.conf $(DESTDIR)$(SYSTEMD_SYSTEM)/nova-doctor-services.service.d/10-nova-doctor.conf
	install -Dm644 data/systemd/doctor/own.conf $(DESTDIR)$(SYSTEMD_USER)/nova-doctor-services.service.d/10-nova-doctor.conf
	install -Dm644 data/systemd/doctor/own.conf $(DESTDIR)$(SYSTEMD_USER)/nova-doctor-services.path.d/10-nova-doctor.conf
	install -Dm644 -t $(DESTDIR)$(SYSTEMD_SYSTEM)/limine-snapper-.service.d data/systemd/system/limine-snapper-.service.d/*.conf
	install -d $(DESTDIR)$(SYSTEMD_USER)/graphical-session.target.wants $(DESTDIR)$(SYSTEMD_USER)/graphical-session-pre.target.wants
	ln -sf ../nova-speaker-tuning-auto.service $(DESTDIR)$(SYSTEMD_USER)/graphical-session.target.wants/nova-speaker-tuning-auto.service
	ln -sf ../nova-doctor-services.service $(DESTDIR)$(SYSTEMD_USER)/graphical-session.target.wants/nova-doctor-services.service
	ln -sf ../nova-doctor-services.path $(DESTDIR)$(SYSTEMD_USER)/graphical-session.target.wants/nova-doctor-services.path
	ln -sf ../nova-flatpak-gl.service $(DESTDIR)$(SYSTEMD_USER)/graphical-session.target.wants/nova-flatpak-gl.service
	ln -sf ../nova-desktop-gpus.path $(DESTDIR)$(SYSTEMD_USER)/graphical-session.target.wants/nova-desktop-gpus.path
	ln -sf ../nova-apps-autoupdate.timer $(DESTDIR)$(SYSTEMD_USER)/graphical-session.target.wants/nova-apps-autoupdate.timer
	ln -sf ../nova-recover-internal-monitor.service $(DESTDIR)$(SYSTEMD_USER)/graphical-session-pre.target.wants/nova-recover-internal-monitor.service
	for name in $(AUTOSTART_OFF); do \
	  ln -sf /dev/null "$(DESTDIR)$(SYSTEMD_USER)/app-$$(printf %s "$$name" | sed 's/-/\\x2d/g')@autostart.service"; \
	done
	install -Dm644 data/systemd/logind.conf.d/10-nova.conf $(DESTDIR)$(PREFIX)/lib/systemd/logind.conf.d/10-nova.conf
	install -Dm644 data/systemd/system.conf.d/10-nova.conf $(DESTDIR)$(PREFIX)/lib/systemd/system.conf.d/10-nova.conf
	install -Dm644 data/systemd/sleep.conf.d/10-nova.conf $(DESTDIR)$(PREFIX)/lib/systemd/sleep.conf.d/10-nova.conf
	install -Dm644 data/systemd/system/tpm2-setup.conf $(DESTDIR)$(SYSTEMD_SYSTEM)/systemd-tpm2-setup.service.d/10-nova.conf
	install -Dm644 data/systemd/system/tpm2-setup.conf $(DESTDIR)$(SYSTEMD_SYSTEM)/systemd-tpm2-setup-early.service.d/10-nova.conf
	for unit in $(TPM2_MEASURE_UNITS); do \
	  install -Dm644 data/systemd/system/tpm2-measure.conf "$(DESTDIR)$(SYSTEMD_SYSTEM)/$$unit.d/10-nova.conf" || exit; \
	done
	install -Dm644 data/systemd/zram-generator.conf.d/10-nova.conf $(DESTDIR)$(PREFIX)/lib/systemd/zram-generator.conf.d/10-nova.conf
	install -Dm644 data/systemd/oomd.conf.d/10-nova.conf $(DESTDIR)$(PREFIX)/lib/systemd/oomd.conf.d/10-nova.conf
	install -Dm644 data/systemd/sysctl.d/90-nova.conf $(DESTDIR)$(PREFIX)/lib/sysctl.d/90-nova.conf
	install -Dm755 data/systemd/nova-memory-reserve $(DESTDIR)$(NOVA_LIB)/nova-memory-reserve
	install -Dm644 data/systemd/system/sysctl-memory-reserve.conf $(DESTDIR)$(SYSTEMD_SYSTEM)/systemd-sysctl.service.d/10-nova-memory-reserve.conf
	install -Dm644 data/systemd/modules-load.d/nova-ntsync.conf $(DESTDIR)$(PREFIX)/lib/modules-load.d/nova-ntsync.conf
	install -Dm644 data/systemd/modules-load.d/nova-tcp-bbr.conf $(DESTDIR)$(PREFIX)/lib/modules-load.d/nova-tcp-bbr.conf
	install -Dm644 data/systemd/tmpfiles.d/nova.conf $(DESTDIR)$(PREFIX)/lib/tmpfiles.d/nova.conf
	install -Dm644 data/systemd/tmpfiles.d/nova-huge-pages.conf $(DESTDIR)$(PREFIX)/lib/tmpfiles.d/nova-huge-pages.conf
