# The session's user units (put-user-units: data/session/install.mk). The
# speaker tuning is for the laptops that have one: nova-audio-tuning starts it.

INSTALL_TARGETS += install-systemd

SPEAKER_TUNING := data/systemd/user/nova-speaker-tuning.service

.PHONY: install-systemd
install-systemd:
	$(call put-user-units,$(filter-out $(SPEAKER_TUNING),$(wildcard data/systemd/user/*)))
	$(call put,644,$(SYSTEMD_USER),$(SPEAKER_TUNING))
