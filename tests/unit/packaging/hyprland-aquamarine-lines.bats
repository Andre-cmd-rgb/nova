#!/usr/bin/env bats

# packaging/hyprland/aquamarine-event-lines.patch leaves out of hyprland.log,
# with Hyprland's logs off and after the first frame, aquamarine's debug lines
# for each input event and each cursor buffer. Which lines those are is
# isAquamarineEventLine(), in the header the patch adds
# (src/debug/log/AquamarineLines.hpp). Here that header is taken from the
# patch and built into a probe: each line given is left out or kept as the
# patched Hyprland would, and the lines of libinput's about a device are held
# against the words of the libinput installed, so that a libinput that words
# them otherwise fails here rather than hiding a device removed.

load ../test_helper

PATCH=$REPO_ROOT/packaging/hyprland/aquamarine-event-lines.patch

setup() {
  setup_scratch
  awk '
    /^\+\+\+ b\/src\/debug\/log\/AquamarineLines\.hpp$/ { inside = 1; next }
    inside && /^diff --git / { exit }
    inside && /^\+/ { print substr($0, 2) }
  ' "$PATCH" >"$SCRATCH/AquamarineLines.hpp"
  cat >"$SCRATCH/probe.cpp" <<'EOF'
#include "AquamarineLines.hpp"

#include <iostream>
#include <string>

// "drop" or "keep" for each line read; with --device-lines, those lines.
int main(int argc, char** argv) {
    if (argc > 1) {
        for (const auto& device : Log::LIBINPUT_DEVICE_LINES)
            std::cout << device << "\n";
        return 0;
    }
    std::string line;
    while (std::getline(std::cin, line))
        std::cout << (Log::isAquamarineEventLine(line) ? "drop" : "keep") << "\n";
}
EOF
  g++ -std=c++20 -o "$SCRATCH/probe" "$SCRATCH/probe.cpp"
}

teardown() { teardown_scratch; }

@test "aquamarine's lines for each input event and cursor buffer are left out; a device's, and every other line, are kept" {
  run "$SCRATCH/probe" <<'EOF'
[libinput] event18 - Touchpad: tap: touch 0 (TOUCH_BEGIN), tap state TAP_STATE_IDLE → TAP_STATE_TOUCH → TAP_STATE_TOUCH
[libinput] event18 - Touchpad: gesture: [1fg] event GESTURE_EVENT_HOLD_TIMEOUT GESTURE_STATE_UNKNOWN → GESTURE_STATE_HOLD
[libinput] event18 - Touchpad: button state: touch 0 from BUTTON_STATE_NONE    event BUTTON_EVENT_IN_AREA     to BUTTON_STATE_AREA
[libinput] Plugin:button-debounce - debounce state: DEBOUNCE_STATE_IS_UP → DEBOUNCE_EVENT_PRESS → DEBOUNCE_STATE_DOWN_WAITING
[libinput] event7  - Mouse: btnscroll: down
drm: Cursor buffer imported into KMS with id 112
[libinput] event23 - Keyboard Dongle: device removed
[libinput] event23 - Keyboard Dongle: is tagged by udev as: Keyboard
[libinput] event23 - Keyboard Dongle: device is a keyboard
[libinput] event24 - Keyboard Dongle Mouse: device is a pointer
[libinput] event9  - Accelerometer: device is an accelerometer, ignoring
[libinput] event25 - Keyboard Dongle: not tagged as supported input device
[libinput] event26 - not using input device '/dev/input/event26'
[libinput] event18 - Touchpad: SYN_DROPPED event - some input events have been lost.
[libinput] event30 - Some Device: was rejected
[libinput] event31  - failed to create input device '/dev/input/event31'
[libinput] event32: opening input device '/dev/input/event32' failed (Permission denied).
[libinput] event33: no device node associated
libinput: New device Keyboard Dongle
udev: new udev remove event for /devices/pci0000:00/0000:00:14.0/usb3/3-2/3-2:1.0
drm: Modesetting eDP-1 with 3840x2400@60.00Hz
drm: Connector 107 connection state: 2
EOF
  [ "$status" -eq 0 ]
  [ "$output" = "drop
drop
drop
drop
drop
drop
keep
keep
keep
keep
keep
keep
keep
keep
keep
keep
keep
keep
keep
keep
keep
keep" ]
}

@test "each line of libinput's about a device that is kept is one the installed libinput logs" {
  local library device
  library=$(compgen -G '/usr/lib/libinput.so.*' | head -n 1)
  [ -n "$library" ]
  run "$SCRATCH/probe" --device-lines
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -ge 5 ]
  for device in "${lines[@]}"; do
    # The device's name and ": " come before libinput's own words.
    grep -qaF -- "${device#: }" "$library" || { echo "libinput no longer logs: $device"; return 1; }
  done
}
