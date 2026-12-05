# Maintainer tools: release pinning, the signed repository, the keyring and Flathub's key, the ISO,
# the site, the shell's plugin index and the offscreen check of its windows,
# the checks of X11 games and of direct scanout in a nested Hyprland (each with
# its C half), of frames drawn straight and of a window's close there, the
# desktop's lateness under load in a VM (latency-check, with its guest and its
# Rust probe in latency/, a crate of the workspace), and the
# three Python ones that make committed files (the wordmark, the emoji list,
# the background in the documentation's pictures).
# They run in CI, when the package is built or by hand, never on an installed
# system, so nothing here is installed; shellcheck reads the shell ones.

SHELL_SOURCES += $(filter-out tools/install.mk tools/latency tools/render-wordmark tools/emoji-list tools/xwayland-game-check.c tools/scanout-check.c,$(wildcard tools/*))

# What pacman runs as root around an upgrade of nova: checked as sh, which
# its first line names (bash -n alone would let a bashism through).
SHELL_SOURCES += packaging/nova/nova.install
