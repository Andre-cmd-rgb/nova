# shellcheck shell=bash
# installer/install-ram.bash: this computer's bad memory, carried into the new
# system. Sourced by nova-install, never run, after the list's reader
# (src/patch/bin/nova-patch-ram; on the stick, beside this file).
#
# An earlier Nova on this computer that kept bad memory out of use (nova patch
# ram) left the list in the firmware, which wiping the disk does not touch.
# It is read here as every Nova reads it, by the same rules: an address in the
# first 1 MiB, where the kernel unpacks itself or past the end of this
# computer's memory makes it a damaged list, one Nova did not write, and one
# in a newer form is a newer Nova's; either is said, in a line. The new
# system's own nova-patch-apply then makes the memory patch from it, in the
# new system, before its boot entries are built, so its first start already
# keeps that memory out of use; it writes nothing into the firmware. A
# portable install takes no patches: it starts other computers.

# The memory patch's boot command line file, in the new system.
INSTALL_RAM_CONF=etc/limine-entry-tool.d/85-nova-patch-ram.conf

# Called by install_bootloader, before limine-update builds the entries.
keep_bad_memory() {
  # The live system's firmware variables and map of the memory, for
  # nova-patch-ram's ram_efivars and ram_memory_map.
  # shellcheck disable=SC2034
  local RAM_EFIVARS=$EFI/efivars RAM_MEMORY_MAP=${EFI%/*}/memmap
  local list status=0 count
  ((!PORTABLE)) || return 0
  list=$(ram_firmware) || status=$?
  case $status in
    0) ;;
    2) warn "Could not carry this computer's bad memory over: a newer Nova listed it."; return 0 ;;
    3) warn "Could not carry this computer's bad memory over: its list could not be read."; return 0 ;;
    *)
      warn "Could not carry this computer's bad memory over: its list is damaged."
      info "After the install, nova patch ram test finds it again."
      return 0
      ;;
  esac
  [[ -n $list ]] || return 0
  if ! in_target /usr/lib/nova/nova-patch-apply ram-restore; then
    warn "Could not carry this computer's bad memory over; the log says why."
    return 0
  fi
  # As the patch has them: spots close together are one.
  count=$(ram_memmap <"$TARGET/$INSTALL_RAM_CONF" | grep -c . || true)
  if ((count == 1)); then
    info "This computer has 1 bad memory spot; Nova keeps it out of use"
  else
    info "This computer has $count bad memory spots; Nova keeps them out of use"
  fi
}
