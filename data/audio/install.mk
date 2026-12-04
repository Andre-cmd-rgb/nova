# Speaker tunings, matched to the machine by nova-audio-tuning; and
# WirePlumber's hook that moves sound to a new output as it is plugged in
# (wireplumber/), in WirePlumber's own folders, where it reads Lua scripts
# and the configuration's fragments from.

INSTALL_TARGETS += install-audio

AUDIO_FILES := $(shell cd data/audio && find . -path ./wireplumber -prune -o -type f -name '*.conf' -print)
WIREPLUMBER_DIR := $(PREFIX)/share/wireplumber

.PHONY: install-audio
install-audio:
	cd data/audio && for f in $(AUDIO_FILES); do install -Dm644 "$$f" "$(DESTDIR)$(NOVA_SHARE)/default/audio/$$f"; done
	install -Dm644 data/audio/wireplumber/new-output.lua "$(DESTDIR)$(WIREPLUMBER_DIR)/scripts/nova/new-output.lua"
	install -Dm644 data/audio/wireplumber/60-nova-new-output.conf "$(DESTDIR)$(WIREPLUMBER_DIR)/wireplumber.conf.d/60-nova-new-output.conf"
